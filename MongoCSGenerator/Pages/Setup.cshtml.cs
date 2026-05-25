using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;
using MongoCSGenerator.Services;

namespace MongoCSGenerator.Pages;

public class SetupModel : PageModel
{
    private readonly PasswordService _passwordService;

    public SetupModel(PasswordService passwordService)
    {
        _passwordService = passwordService;
    }

    public string? Error { get; set; }

    public IActionResult OnGet()
    {
        if (_passwordService.IsSetupComplete)
            return Redirect("/login");
        return Page();
    }

    public IActionResult OnPost(string adminPassword, string adminPasswordConfirm,
                                 string userPassword, string userPasswordConfirm)
    {
        if (_passwordService.IsSetupComplete)
            return Redirect("/login");

        if (string.IsNullOrWhiteSpace(adminPassword) || adminPassword.Length < 6)
        {
            Error = "Admin password must be at least 6 characters.";
            return Page();
        }
        if (adminPassword != adminPasswordConfirm)
        {
            Error = "Admin passwords do not match.";
            return Page();
        }
        if (string.IsNullOrWhiteSpace(userPassword) || userPassword.Length < 6)
        {
            Error = "User password must be at least 6 characters.";
            return Page();
        }
        if (userPassword != userPasswordConfirm)
        {
            Error = "User passwords do not match.";
            return Page();
        }

        _passwordService.SetPasswords(adminPassword, userPassword);
        return Redirect("/login");
    }
}
