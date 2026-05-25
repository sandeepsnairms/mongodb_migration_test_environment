#!/bin/bash
set -e

# Arguments: $1=MONGODB_PORT $2=MONGODB_VERSION $3=MONGO_ROOT_USER $4=MONGO_ROOT_PASS $5=PUBLIC_IP

echo "=== MongoDB Native Installation Script ==="
echo "Starting installation at $(date)"

MONGODB_PORT=$1
MONGODB_VERSION=$2
MONGO_ROOT_USER=$3
MONGO_ROOT_PASS=$4
PUBLIC_IP=$5

# ============================================================
# Idempotency check: if MongoDB is already running with auth
# and the root user can authenticate, skip the entire install.
# ============================================================
if systemctl is-active --quiet mongod 2>/dev/null; then
    echo "[IDEMPOTENT] MongoDB service is already running. Checking auth..."
    if mongosh --port "$MONGODB_PORT" --quiet \
        --eval "db.adminCommand({ping:1})" \
        -u "$MONGO_ROOT_USER" -p "$MONGO_ROOT_PASS" --authenticationDatabase admin 2>/dev/null | grep -q "ok"; then
        echo "[IDEMPOTENT] MongoDB is already configured and running. Nothing to do."
        PRIVATE_IP=$(hostname -I | awk '{print $1}')
        echo ""
        echo "============================================"
        echo "MongoDB is already running!"
        echo "Private IP (replica set): ${PRIVATE_IP}:${MONGODB_PORT}"
        echo "Public IP (Load Balancer): ${PUBLIC_IP}:${MONGODB_PORT}"
        echo "Port: ${MONGODB_PORT}"
        echo "Username: ${MONGO_ROOT_USER}"
        echo ""
        echo "Connection String (for external clients through Load Balancer):"
        echo "mongodb://${MONGO_ROOT_USER}:<password>@${PUBLIC_IP}:${MONGODB_PORT}/?directConnection=true"
        echo ""
        echo "IMPORTANT: Use directConnection=true when connecting through Load Balancer"
        echo "============================================"
        exit 0
    fi
    echo "[IDEMPOTENT] MongoDB running but auth check failed. Will re-initialize..."
    # Stop the existing service before re-init
    systemctl stop mongod || true
fi

# Update system
echo "[1/8] Updating system packages..."
export DEBIAN_FRONTEND=noninteractive
# Clean stale apt cache (Azure VMs can have corrupt lists)
rm -rf /var/lib/apt/lists/*
apt-get update -qq
apt-get upgrade -y -qq

# Install MongoDB from official repo (no Docker required)
echo "[2/8] Installing MongoDB ${MONGODB_VERSION} from official repository..."
apt-get install -y -qq gnupg curl

# Determine major version for repo (e.g., "8.0" from "8.0" or "8.0.17")
MONGO_MAJOR=$(echo "$MONGODB_VERSION" | grep -oP '^\d+\.\d+')

# Add MongoDB official GPG key and repo
curl -fsSL "https://www.mongodb.org/static/pgp/server-${MONGO_MAJOR}.asc" | gpg --dearmor -o /usr/share/keyrings/mongodb-server-${MONGO_MAJOR}.gpg
echo "deb [ arch=amd64 signed-by=/usr/share/keyrings/mongodb-server-${MONGO_MAJOR}.gpg ] https://repo.mongodb.org/apt/ubuntu jammy/mongodb-org/${MONGO_MAJOR} multiverse" > /etc/apt/sources.list.d/mongodb-org-${MONGO_MAJOR}.list
apt-get update -qq
apt-get install -y -qq mongodb-org

echo "Installed MongoDB version:"
mongod --version

# Format and mount data disk
echo "[3/8] Configuring data disk..."
mkdir -p /datadisk

# Use Azure's stable LUN0 symlink (deploy script attaches data disk at LUN 0)
AZURE_LUN0="/dev/disk/azure/scsi1/lun0"

# Wait for data disk to appear (can take a few seconds after VM boot)
echo "  Waiting for data disk at $AZURE_LUN0..."
WAIT_SECONDS=0
while [ ! -e "$AZURE_LUN0" ] && [ $WAIT_SECONDS -lt 60 ]; do
    sleep 2
    WAIT_SECONDS=$((WAIT_SECONDS + 2))
done

if [ ! -e "$AZURE_LUN0" ]; then
    echo "ERROR: Data disk not found at $AZURE_LUN0 after 60s. Is the disk attached at LUN 0?"
    echo "Available disks:"
    lsblk -d -n -o NAME,SIZE,TYPE
    ls -la /dev/disk/azure/scsi1/ 2>/dev/null || echo "No Azure SCSI symlinks found"
    exit 1
fi

# Resolve symlink to actual device (e.g., /dev/sdc)
DATA_DISK=$(readlink -f "$AZURE_LUN0")
echo "  Data disk: $DATA_DISK (via $AZURE_LUN0)"

# Format if not already formatted
if ! blkid "$DATA_DISK" | grep -q "TYPE"; then
    echo "  Formatting $DATA_DISK as ext4..."
    mkfs.ext4 -F "$DATA_DISK"
    echo "  Format complete."
fi

# Add to fstab if not already there
if ! grep -q "/datadisk" /etc/fstab; then
    DISK_UUID=$(blkid -s UUID -o value "$DATA_DISK")
    if [ -z "$DISK_UUID" ]; then
        echo "ERROR: Failed to get UUID for $DATA_DISK after formatting"
        blkid "$DATA_DISK"
        exit 1
    fi
    echo "UUID=$DISK_UUID /datadisk ext4 defaults,nofail 0 2" >> /etc/fstab
    echo "  Added to fstab: UUID=$DISK_UUID"
fi

# Mount and verify
mount -a
if ! mountpoint -q /datadisk; then
    echo "ERROR: /datadisk is not mounted after mount -a"
    echo "fstab entry:"
    grep datadisk /etc/fstab
    echo "Disk info:"
    blkid "$DATA_DISK"
    exit 1
fi
echo "  Mounted at /datadisk ($(df -h /datadisk | tail -1 | awk '{print $2}') total)"

# Create MongoDB directories on data disk
echo "[4/8] Creating MongoDB directories..."
mkdir -p /datadisk/mongodb/data
mkdir -p /datadisk/mongodb/logs
chown -R mongodb:mongodb /datadisk/mongodb

# Create MongoDB keyfile for replica set authentication
echo "[5/8] Creating MongoDB keyfile for replica set..."
openssl rand -base64 756 > /datadisk/mongodb/mongodb-keyfile
chmod 400 /datadisk/mongodb/mongodb-keyfile
chown mongodb:mongodb /datadisk/mongodb/mongodb-keyfile

# Configure MongoDB (final config with auth + keyfile + replica set)
echo "[6/8] Writing MongoDB configuration..."
cat > /etc/mongod.conf <<EOF
# mongod.conf - generated by deploy script

storage:
  dbPath: /datadisk/mongodb/data
  wiredTiger:
    engineConfig:
      cacheSizeGB: $(awk '/MemTotal/{printf "%.0f", ($2/1024/1024)*0.5 - 1}' /proc/meminfo)

systemLog:
  destination: file
  logAppend: true
  path: /datadisk/mongodb/logs/mongod.log

net:
  port: ${MONGODB_PORT}
  bindIp: 0.0.0.0

processManagement:
  timeZoneInfo: /usr/share/zoneinfo

security:
  authorization: enabled
  keyFile: /datadisk/mongodb/mongodb-keyfile

replication:
  replSetName: rs0
EOF
echo "  WiredTiger cache: $(awk '/MemTotal/{printf "%.0f", ($2/1024/1024)*0.5 - 1}' /proc/meminfo) GB (leaves RAM for OS + mongorestore)"

# ============================================================
# Step 7: Initialize replica set and create root user
# We start a TEMPORARY mongod (no auth, localhost-only) to set up
# the replica set and create the root user. Then we stop it and
# start the real systemd service with full auth.
# ============================================================
echo "[7/8] Starting MongoDB and initializing replica set..."

# Temporary config: no auth, no keyfile, bind to all interfaces
# (needed so rs.initiate with private IP can match this node)
# Safe: no auth is enabled, runs only ~30s, NSG blocks external access
cat > /tmp/mongod-init.conf <<EOF
storage:
  dbPath: /datadisk/mongodb/data

systemLog:
  destination: file
  logAppend: true
  path: /datadisk/mongodb/logs/mongod.log

net:
  port: ${MONGODB_PORT}
  bindIp: 0.0.0.0

processManagement:
  timeZoneInfo: /usr/share/zoneinfo
  fork: true
  pidFilePath: /tmp/mongod-init.pid

replication:
  replSetName: rs0
EOF

# Ensure mongod can write to data/log dirs
chown -R mongodb:mongodb /datadisk/mongodb/

# Start temp mongod as mongodb user (no auth, localhost only)
# Using runuser instead of sudo for reliability with service accounts
runuser -u mongodb -- mongod --config /tmp/mongod-init.conf
echo "Temp mongod started (PID: $(cat /tmp/mongod-init.pid 2>/dev/null || echo 'unknown'))"

# Wait for MongoDB to start
echo "Waiting for MongoDB to start..."
MONGO_READY=false
for i in $(seq 1 30); do
    if mongosh --port ${MONGODB_PORT} --quiet --eval "db.runCommand({ping:1})" > /dev/null 2>&1; then
        echo "MongoDB is ready."
        MONGO_READY=true
        break
    fi
    sleep 2
done

if [ "$MONGO_READY" != "true" ]; then
    echo "ERROR: MongoDB failed to start. Check /datadisk/mongodb/logs/mongod.log"
    tail -20 /datadisk/mongodb/logs/mongod.log
    exit 1
fi

# Get private IP address for replica set configuration
PRIVATE_IP=$(hostname -I | awk '{print $1}')
echo "Detected private IP: $PRIVATE_IP"

# Initialize replica set with private IP (Load Balancer handles external routing)
echo "Initializing replica set..."
# Use env vars to avoid shell quoting issues in --eval
export RS_HOST="${PRIVATE_IP}:${MONGODB_PORT}"
mongosh --port ${MONGODB_PORT} --quiet --eval '
  rs.initiate({_id: "rs0", members: [{_id: 0, host: process.env.RS_HOST}]});
'

# Wait for replica set to elect primary
echo "Waiting for replica set primary election..."
for i in $(seq 1 30); do
    IS_PRIMARY=$(mongosh --port ${MONGODB_PORT} --quiet --eval 'rs.isMaster().ismaster' 2>/dev/null)
    if [ "$IS_PRIMARY" = "true" ]; then
        echo "Node is PRIMARY."
        break
    fi
    sleep 2
done

# Create root user using env vars (avoids password quoting issues in shell)
echo "Creating root user..."
export MDB_USER="$MONGO_ROOT_USER"
export MDB_PASS="$MONGO_ROOT_PASS"
mongosh --port ${MONGODB_PORT} --quiet --eval '
  db = db.getSiblingDB("admin");
  db.createUser({
    user: process.env.MDB_USER,
    pwd: process.env.MDB_PASS,
    roles: ["root"]
  });
  print("Root user created successfully");
'

# Verify user was created
USER_COUNT=$(mongosh --port ${MONGODB_PORT} --quiet --eval 'db.getSiblingDB("admin").system.users.countDocuments({})' 2>/dev/null)
echo "Users in admin database: $USER_COUNT"
if [ "$USER_COUNT" = "0" ] || [ -z "$USER_COUNT" ]; then
    echo "ERROR: Root user creation failed!"
    exit 1
fi

# Stop the temporary mongod
echo "Stopping temporary MongoDB instance..."
if [ -f /tmp/mongod-init.pid ]; then
    kill $(cat /tmp/mongod-init.pid) 2>/dev/null || true
fi
# Fallback: kill any remaining mongod processes
sleep 3
pkill -x mongod 2>/dev/null || true
sleep 2

# Verify port is free
if ss -tlnp | grep -q ":${MONGODB_PORT}"; then
    echo "WARN: Port ${MONGODB_PORT} still in use, force killing..."
    pkill -9 -x mongod 2>/dev/null || true
    sleep 2
fi

# Ensure all files are owned by mongodb user
chown -R mongodb:mongodb /datadisk/mongodb/
rm -f /tmp/mongod-init.conf /tmp/mongod-init.pid

# ============================================================
# Step 8: Start the real systemd service with full auth
# ============================================================
echo "[8/8] Starting MongoDB with authentication enabled..."
systemctl enable mongod
systemctl start mongod

# Wait for mongod to be ready with auth
echo "Waiting for MongoDB (with auth) to start..."
for i in $(seq 1 30); do
    if mongosh --port ${MONGODB_PORT} --quiet -u "$MONGO_ROOT_USER" -p "$MONGO_ROOT_PASS" --authenticationDatabase admin --eval "db.runCommand({ping:1})" > /dev/null 2>&1; then
        echo "MongoDB with auth is ready."
        break
    fi
    sleep 2
done

# Verify service is running
if ! systemctl is-active --quiet mongod; then
    echo "ERROR: mongod service failed to start!"
    journalctl -u mongod --no-pager -n 20
    tail -20 /datadisk/mongodb/logs/mongod.log
    exit 1
fi

# Verify listening on 0.0.0.0 (not just localhost)
LISTEN_ADDR=$(ss -tlnp | grep ":${MONGODB_PORT}" | awk '{print $4}')
echo "MongoDB listening on: $LISTEN_ADDR"

# Verify replica set status with auth
echo "Verifying MongoDB setup..."
mongosh --port ${MONGODB_PORT} --quiet -u "$MONGO_ROOT_USER" -p "$MONGO_ROOT_PASS" --authenticationDatabase admin --eval '
  print("Authentication successful");
  print("Replica Set Status:");
  const rsStatus = rs.status();
  print("  State: " + rsStatus.members[0].stateStr);
  print("  Host: " + rsStatus.members[0].name);
  print("Change Streams: Enabled");
'

echo "=== Installation completed successfully at $(date) ==="
echo ""
echo "MongoDB Connection Details:"
echo "============================"
echo "Private IP (replica set): $PRIVATE_IP:$MONGODB_PORT"
echo "Public IP (Load Balancer): $PUBLIC_IP"
echo "Port: $MONGODB_PORT"
echo "Username: $MONGO_ROOT_USER"
echo ""
echo "Connection String (for external clients through Load Balancer):"
echo "mongodb://$MONGO_ROOT_USER:<password>@$PUBLIC_IP:$MONGODB_PORT/?directConnection=true"
echo ""
echo "IMPORTANT: Use directConnection=true when connecting through Load Balancer"
