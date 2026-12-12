using System.Security.Claims;
using Microsoft.AspNetCore.Antiforgery;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.AspNetCore.Http.Features;
using Microsoft.AspNetCore.Mvc;
using XlsxSum;

if (args is ["hash-password"]) return HashPasswordCommand.Run();

const long MaxFileBytes = 10 * 1024 * 1024;
const long MaxRequestBytes = MaxFileBytes + 64 * 1024; // room for the other form fields
const long MaxDrainBytes = 100 * 1024 * 1024;
const string TooLarge = "That file is too large. The limit is 10 MB.";

var builder = WebApplication.CreateBuilder(args);

builder.Services.AddSingleton<SingleUser>();
// Cookies are marked Secure whenever the request is HTTPS. In AWS the load balancer terminates HTTPS, and
// ASPNETCORE_FORWARDEDHEADERS_ENABLED makes the app trust its X-Forwarded-Proto header.
builder.Services.AddAntiforgery(o => o.Cookie.SecurePolicy = CookieSecurePolicy.SameAsRequest);
builder.Services.AddAuthorization();
builder.Services.AddAuthentication(CookieAuthenticationDefaults.AuthenticationScheme)
    .AddCookie(o =>
    {
        o.LoginPath = "/login";
        o.Cookie.SecurePolicy = CookieSecurePolicy.SameAsRequest;
        o.ExpireTimeSpan = TimeSpan.FromHours(8);
    });
// Return 400 for a bad form in Development too, instead of throwing.
builder.Services.Configure<RouteHandlerOptions>(o => o.ThrowOnBadRequest = false);

var app = builder.Build();

// Fail at startup, not at first login, if the credentials are missing.
app.Services.GetRequiredService<SingleUser>();

// Gives otherwise empty error responses (such as a stale antiforgery token) a readable page.
app.UseStatusCodePages(async context =>
{
    var status = context.HttpContext.Response.StatusCode;
    var message = status switch
    {
        400 => "That form was invalid or had expired. Please go back and try again.",
        404 => "Page not found.",
        _ => $"The request failed (status {status}).",
    };
    await Pages.Message(message, status).ExecuteAsync(context.HttpContext);
});

app.UseAuthentication();
app.UseAuthorization();

// Runs before antiforgery, which would otherwise read the whole oversized body to find its token.
app.Use(async (context, next) =>
{
    if (context.Request.ContentLength is not > MaxRequestBytes)
    {
        await next(context);
        return;
    }

    // Browsers show "connection reset" instead of our message if we reply mid-upload, so read and
    // discard the body first. Only for signed-in users, and only up to a limit.
    if (context.User.Identity?.IsAuthenticated == true && context.Request.ContentLength <= MaxDrainBytes)
    {
        context.Features.GetRequiredFeature<IHttpMaxRequestBodySizeFeature>().MaxRequestBodySize = MaxDrainBytes;
        await context.Request.Body.CopyToAsync(Stream.Null, context.RequestAborted);
    }
    await Pages.Message(TooLarge, StatusCodes.Status413PayloadTooLarge).ExecuteAsync(context);
});

app.UseAntiforgery();

app.MapGet("/health", () => Results.Text("ok"));

app.MapGet("/login", (HttpContext context, IAntiforgery antiforgery) =>
    context.User.Identity?.IsAuthenticated == true
        ? Results.Redirect("/")
        : Pages.Login(antiforgery.GetAndStoreTokens(context)));

app.MapPost("/login", async (
    HttpContext context, IAntiforgery antiforgery, SingleUser user,
    [FromForm] string? username, [FromForm] string? password) =>
{
    if (!user.Verify(username ?? "", password ?? ""))
        return Pages.Login(antiforgery.GetAndStoreTokens(context), "Wrong username or password.");

    var identity = new ClaimsIdentity(
        [new Claim(ClaimTypes.Name, user.Username)], CookieAuthenticationDefaults.AuthenticationScheme);
    await context.SignInAsync(new ClaimsPrincipal(identity));
    return Results.Redirect("/");
});

app.MapPost("/logout", async (HttpContext context, IAntiforgery antiforgery) =>
{
    // No form parameters are bound here, so the framework doesn't enforce the token for us.
    if (!await antiforgery.IsRequestValidAsync(context)) return Results.BadRequest();
    await context.SignOutAsync();
    return Results.Redirect("/login");
});

app.MapGet("/", (HttpContext context, IAntiforgery antiforgery) =>
    Pages.Upload(antiforgery.GetAndStoreTokens(context))).RequireAuthorization();

app.MapPost("/sum", (
    HttpContext context, IAntiforgery antiforgery, ILogger<Program> logger,
    IFormFile? file, [FromForm] string? column) =>
{
    var token = antiforgery.GetAndStoreTokens(context);
    column = string.IsNullOrWhiteSpace(column) ? "A" : column.Trim().ToUpperInvariant();

    if (file is null || file.Length == 0)
        return Pages.UploadError(token, "Choose a non-empty .xlsx file.", column);
    if (file.Length > MaxFileBytes)
        return Pages.UploadError(token, TooLarge, column, StatusCodes.Status413PayloadTooLarge);
    if (!Path.GetExtension(file.FileName).Equals(".xlsx", StringComparison.OrdinalIgnoreCase))
        return Pages.UploadError(token, "Only .xlsx files are supported.", column);

    try
    {
        using var stream = file.OpenReadStream();
        return Pages.Result(token, file.FileName, column, ColumnSummer.Sum(stream, column));
    }
    catch (InvalidUploadException ex)
    {
        logger.LogWarning(ex, "Upload rejected");
        return Pages.UploadError(token, ex.Message, column);
    }
}).RequireAuthorization();

app.Run();
return 0;
