using System.Security.Cryptography;
using System.Text;
using Microsoft.AspNetCore.Identity;

namespace XlsxSum;

/// <summary>The one account allowed to sign in, read from configuration.</summary>
public sealed class SingleUser
{
    private readonly PasswordHasher<string> _hasher = new();
    private readonly string _passwordHash;

    public string Username { get; }

    public SingleUser(IConfiguration config)
    {
        Username = Required(config, "Auth:Username");
        _passwordHash = Required(config, "Auth:PasswordHash");
        if (!Convert.TryFromBase64String(_passwordHash, new byte[_passwordHash.Length], out _))
            throw new InvalidOperationException("Auth:PasswordHash is not a valid hash. Create one with the hash-password command.");
    }

    public bool Verify(string username, string password)
    {
        // Check both every time, so response time doesn't reveal whether the username was right.
        var passwordOk = _hasher.VerifyHashedPassword("", _passwordHash, password) != PasswordVerificationResult.Failed;
        var usernameOk = CryptographicOperations.FixedTimeEquals(
            Encoding.UTF8.GetBytes(username), Encoding.UTF8.GetBytes(Username));
        return passwordOk && usernameOk;
    }

    private static string Required(IConfiguration config, string key) =>
        config[key] is { Length: > 0 } value
            ? value
            : throw new InvalidOperationException($"Missing configuration value '{key}'. See README.md.");
}
