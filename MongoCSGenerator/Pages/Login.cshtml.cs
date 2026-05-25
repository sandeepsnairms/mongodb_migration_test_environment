using System.Security.Claims;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;
using MongoCSGenerator.Services;

namespace MongoCSGenerator.Pages;

public class LoginModel : PageModel
{
    private readonly PasswordService _passwordService;

    public LoginModel(PasswordService passwordService)
    {
        _passwordService = passwordService;
    }

    public string? Error { get; set; }

    public IActionResult OnGet()
    {
        if (!_passwordService.IsSetupComplete)
            return Redirect("/setup");
        return Page();
    }

    public async Task<IActionResult> OnPostAsync(string role, string password)
    {
        if (!_passwordService.IsSetupComplete)
            return Redirect("/setup");

        bool valid = role == "admin"
            ? _passwordService.VerifyAdmin(password)
            : _passwordService.VerifyUser(password);

        if (!valid)
        {
            Error = "Invalid password.";
            return Page();
        }

        var claims = new List<Claim>
        {
            new(ClaimTypes.Role, role),
            new(ClaimTypes.Name, role)
        };
        var identity = new ClaimsIdentity(claims, CookieAuthenticationDefaults.AuthenticationScheme);
        await HttpContext.SignInAsync("Cookies", new ClaimsPrincipal(identity));

        return Redirect(role == "admin" ? "/admin" : "/dashboard");
    }
}
