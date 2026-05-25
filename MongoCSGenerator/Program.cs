using System.Security.Claims;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.Cookies;
using MongoCSGenerator.Hubs;
using MongoCSGenerator.Services;

var builder = WebApplication.CreateBuilder(args);

builder.Services.AddRazorPages();
builder.Services.AddServerSideBlazor()
    .AddCircuitOptions(o => o.DetailedErrors = true);
builder.Services.AddSignalR();

builder.Services.AddSingleton<PasswordService>();
builder.Services.AddSingleton<MetricsCollector>();
builder.Services.AddSingleton<WorkloadService>();

builder.Services.AddAuthentication("Cookies")
    .AddCookie("Cookies", options =>
    {
        options.LoginPath = "/login";
        options.AccessDeniedPath = "/login";
        options.Cookie.Name = "MongoCSGen.Auth";
    });
builder.Services.AddAuthorization();
builder.Services.AddHttpContextAccessor();

var app = builder.Build();

if (!app.Environment.IsDevelopment())
{
    app.UseHsts();
}

app.UseHttpsRedirection();
app.UseStaticFiles();
app.UseRouting();

app.UseAuthentication();
app.UseAuthorization();

// Auth signout endpoint
app.MapGet("/auth/signout", async (HttpContext ctx) =>
{
    await ctx.SignOutAsync("Cookies");
    ctx.Response.Redirect("/login");
});

app.MapGet("/auth/signout", async (HttpContext ctx) =>
{
    await ctx.SignOutAsync("Cookies");
    ctx.Response.Redirect("/login");
});

app.MapBlazorHub();
app.MapHub<MetricsHub>("/hubs/metrics");
app.MapFallbackToPage("/_Host");

app.Run();
