using System.Net;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Identity;
using Microsoft.AspNetCore.Mvc.Testing;

namespace XlsxSum.Tests;

public class AppTests
{
    [Fact]
    public async Task Health_is_anonymous_and_home_redirects_to_login()
    {
        await using var factory = new WebApplicationFactory<Program>().WithWebHostBuilder(b =>
        {
            b.UseSetting("Auth:Username", "test");
            b.UseSetting("Auth:PasswordHash", new PasswordHasher<string>().HashPassword("", "test"));
        });
        using var client = factory.CreateClient(new() { AllowAutoRedirect = false });

        var health = await client.GetAsync("/health");
        var home = await client.GetAsync("/");

        Assert.Equal(HttpStatusCode.OK, health.StatusCode);
        Assert.Equal(HttpStatusCode.Redirect, home.StatusCode);
        Assert.Equal("/login", home.Headers.Location!.IsAbsoluteUri
            ? home.Headers.Location.AbsolutePath
            : home.Headers.Location.OriginalString.Split('?')[0]);
    }
}
