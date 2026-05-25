window.metricsChart = {
    _totalChart: null,
    _collectionCharts: {},  // key: collection name -> Chart instance
    _connection: null,
    _dotNetRef: null,
    _maxPoints: 300,
    _labels: [],

    _opColors: {
        Insert: { border: '#198754', bg: 'rgba(25,135,84,0.15)' },
        Update: { border: '#0d6efd', bg: 'rgba(13,110,253,0.15)' },
        Delete: { border: '#dc3545', bg: 'rgba(220,53,69,0.15)' }
    },

    init: function () {
        var ctx = document.getElementById('chart-total');
        if (!ctx) return;

        this._labels = [];
        this._collectionCharts = {};

        this._totalChart = new Chart(ctx, {
            type: 'line',
            data: {
                labels: [],
                datasets: [
                    this._makeDataset('Inserts', 'Insert'),
                    this._makeDataset('Updates', 'Update'),
                    this._makeDataset('Deletes', 'Delete')
                ]
            },
            options: this._chartOptions('Total Operations')
        });
    },

    _makeDataset: function (label, opType) {
        var c = this._opColors[opType];
        return {
            label: label,
            data: [],
            borderColor: c.border,
            backgroundColor: c.bg,
            borderWidth: 2,
            tension: 0.3,
            fill: true,
            pointRadius: 0
        };
    },

    _chartOptions: function (title) {
        return {
            responsive: true,
            maintainAspectRatio: true,
            animation: { duration: 0 },
            interaction: { intersect: false, mode: 'index' },
            scales: {
                x: {
                    display: true,
                    ticks: { maxTicksLimit: 10, font: { size: 10 } },
                    grid: { display: false }
                },
                y: {
                    beginAtZero: true,
                    title: { display: true, text: 'Ops/s', font: { size: 10 } },
                    ticks: { font: { size: 10 }, stepSize: 1 },
                    grid: { color: 'rgba(0,0,0,0.05)' }
                }
            },
            plugins: {
                legend: {
                    position: 'top',
                    labels: { boxWidth: 12, font: { size: 11 }, padding: 8 }
                },
                title: {
                    display: !!title,
                    text: title || '',
                    font: { size: 13 }
                }
            }
        };
    },

    _getOrCreateCollectionChart: function (collectionName) {
        if (this._collectionCharts[collectionName]) {
            return this._collectionCharts[collectionName];
        }

        // Create DOM elements for new collection panel
        var container = document.getElementById('collectionCharts');
        if (!container) return null;

        var col = document.createElement('div');
        col.className = 'col-md-6 col-xl-4';

        var card = document.createElement('div');
        card.className = 'card';

        var header = document.createElement('div');
        header.className = 'card-header py-2';
        header.innerHTML = '<strong>' + this._escapeHtml(collectionName) + '</strong>';

        var body = document.createElement('div');
        body.className = 'card-body py-2';

        var canvas = document.createElement('canvas');
        canvas.height = 150;

        body.appendChild(canvas);
        card.appendChild(header);
        card.appendChild(body);
        col.appendChild(card);
        container.appendChild(col);

        // Backfill labels
        var backfill = new Array(this._labels.length).fill(0);

        var chart = new Chart(canvas, {
            type: 'line',
            data: {
                labels: this._labels.slice(),
                datasets: [
                    { ...this._makeDataset('Insert', 'Insert'), data: backfill.slice() },
                    { ...this._makeDataset('Update', 'Update'), data: backfill.slice() },
                    { ...this._makeDataset('Delete', 'Delete'), data: backfill.slice() }
                ]
            },
            options: this._chartOptions(null)
        });

        this._collectionCharts[collectionName] = chart;
        return chart;
    },

    _escapeHtml: function (str) {
        var div = document.createElement('div');
        div.textContent = str;
        return div.innerHTML;
    },

    _trimData: function (chart) {
        while (chart.data.labels.length > this._maxPoints) {
            chart.data.labels.shift();
            for (var i = 0; i < chart.data.datasets.length; i++) {
                chart.data.datasets[i].data.shift();
            }
        }
    },

    connectHub: function (dotNetRef) {
        this._dotNetRef = dotNetRef;
        this._connection = new signalR.HubConnectionBuilder()
            .withUrl("/hubs/metrics")
            .withAutomaticReconnect()
            .build();

        var self = this;

        this._connection.on("ReceiveMetrics", function (timestamp, insertCount, updateCount, deleteCount, byCollection) {
            var label = new Date(timestamp).toLocaleTimeString();
            self._labels.push(label);

            // Trim master label list
            while (self._labels.length > self._maxPoints) {
                self._labels.shift();
            }

            // Update total chart
            if (self._totalChart) {
                self._totalChart.data.labels.push(label);
                self._totalChart.data.datasets[0].data.push(insertCount);
                self._totalChart.data.datasets[1].data.push(updateCount);
                self._totalChart.data.datasets[2].data.push(deleteCount);
                self._trimData(self._totalChart);
                self._totalChart.update('none');
            }

            // Update per-collection charts
            // First, push 0 to all existing collection charts for this tick
            for (var name in self._collectionCharts) {
                var ch = self._collectionCharts[name];
                ch.data.labels.push(label);
                ch.data.datasets[0].data.push(0);
                ch.data.datasets[1].data.push(0);
                ch.data.datasets[2].data.push(0);
            }

            // Then fill in actual values
            if (byCollection) {
                for (var col in byCollection) {
                    var chart = self._getOrCreateCollectionChart(col);
                    if (!chart) continue;

                    var ops = byCollection[col];
                    var len = chart.data.datasets[0].data.length;
                    chart.data.datasets[0].data[len - 1] = ops.insertCount || 0;
                    chart.data.datasets[1].data[len - 1] = ops.updateCount || 0;
                    chart.data.datasets[2].data[len - 1] = ops.deleteCount || 0;
                }
            }

            // Trim and update all collection charts
            for (var name in self._collectionCharts) {
                self._trimData(self._collectionCharts[name]);
                self._collectionCharts[name].update('none');
            }
        });

        this._connection.on("WorkloadStatus", function (isRunning, opsPerSecond, collections) {
            if (self._dotNetRef) {
                self._dotNetRef.invokeMethodAsync('OnWorkloadStatus', isRunning, opsPerSecond, collections);
            }
        });

        this._connection.start().catch(function (err) {
            console.error("SignalR connection error:", err);
        });
    },

    dispose: function () {
        if (this._connection) {
            this._connection.stop();
            this._connection = null;
        }
        if (this._totalChart) {
            this._totalChart.destroy();
            this._totalChart = null;
        }
        for (var name in this._collectionCharts) {
            this._collectionCharts[name].destroy();
        }
        this._collectionCharts = {};
        this._dotNetRef = null;
    }
};
