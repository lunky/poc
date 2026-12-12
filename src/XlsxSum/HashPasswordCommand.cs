using System.Text;
using Microsoft.AspNetCore.Identity;

namespace XlsxSum;

/// <summary>`dotnet run --project src/XlsxSum -- hash-password`</summary>
public static class HashPasswordCommand
{
    public static int Run()
    {
        // Prompts go to stderr so that stdout holds only the hash.
        var password = ReadPassword("Password: ");
        if (password.Length == 0)
        {
            Console.Error.WriteLine("Password must not be empty.");
            return 1;
        }
        if (!Console.IsInputRedirected && ReadPassword("Confirm:  ") != password)
        {
            Console.Error.WriteLine("Passwords do not match.");
            return 1;
        }

        Console.WriteLine(new PasswordHasher<string>().HashPassword("", password));
        return 0;
    }

    private static string ReadPassword(string prompt)
    {
        if (Console.IsInputRedirected) return Console.ReadLine() ?? "";

        Console.Error.Write(prompt);
        var password = new StringBuilder();
        while (true)
        {
            var key = Console.ReadKey(intercept: true);
            if (key.Key == ConsoleKey.Enter) break;
            if (key.Key == ConsoleKey.Backspace)
            {
                if (password.Length > 0) password.Length--;
            }
            else if (!char.IsControl(key.KeyChar))
            {
                password.Append(key.KeyChar);
            }
        }
        Console.Error.WriteLine();
        return password.ToString();
    }
}
