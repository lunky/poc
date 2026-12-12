using System.Globalization;
using System.Text.Encodings.Web;
using Microsoft.AspNetCore.Antiforgery;

namespace XlsxSum;

/// <summary>Server-rendered HTML. Anything that isn't a constant goes through <see cref="E"/>.</summary>
public static class Pages
{
    public static IResult Login(AntiforgeryTokenSet token, string? error = null) =>
        Page("Sign in", $"""
            {Error(error)}
            <form method="post" action="/login">
              {TokenField(token)}
              <label>Username <input name="username" autocomplete="username" required autofocus></label>
              <label>Password <input name="password" type="password" autocomplete="current-password" required></label>
              <button>Sign in</button>
            </form>
            """, error is null ? 200 : 401);

    public static IResult Upload(AntiforgeryTokenSet token, string column = "A") =>
        Page("Demo Successful!", UploadBody(token, column));

    public static IResult UploadError(AntiforgeryTokenSet token, string error, string column = "A", int status = 400) =>
        Page("Demo Successful!", Error(error) + UploadBody(token, column), status);

    public static IResult Result(AntiforgeryTokenSet token, string fileName, string column, ColumnSum sum) =>
        Page("Demo Successful!", $"""
            <p class="result" role="status">
              Column {E(column)} of {E(fileName)}:
              <strong>{E(FormatTotal(sum.Total))}</strong>
              ({sum.CellCount} numeric {(sum.CellCount == 1 ? "cell" : "cells")} counted)
            </p>
            {UploadBody(token, column)}
            """);

    public static IResult Message(string message, int status) =>
        Page("Something went wrong", $"""{Error(message)}<p><a href="/">Back to the start</a></p>""", status);

    // 15 significant digits, like Excel, so 0.1 + 0.2 shows as 0.3.
    private static string FormatTotal(double total) => total.ToString("G15", CultureInfo.InvariantCulture);

    private static string UploadBody(AntiforgeryTokenSet token, string column) => $"""
        <form method="post" action="/sum" enctype="multipart/form-data">
          {TokenField(token)}
          <label>Excel file (.xlsx, up to 10 MB) <input type="file" name="file" accept=".xlsx" required></label>
          <label>Column letter <input name="column" value="{E(column)}" maxlength="3" size="4" required></label>
          <button>Sum</button>
        </form>
        <form method="post" action="/logout">
          {TokenField(token)}
          <button>Sign out</button>
        </form>
        """;

    private static string Error(string? error) =>
        error is null ? "" : $"""<p class="error" role="alert">{E(error)}</p>""";

    private static string TokenField(AntiforgeryTokenSet token) =>
        $"""<input type="hidden" name="{E(token.FormFieldName)}" value="{E(token.RequestToken!)}">""";

    private static string E(string value) => HtmlEncoder.Default.Encode(value);

    private static IResult Page(string title, string body, int status = 200) =>
        Results.Content($$"""
            <!DOCTYPE html>
            <html lang="en">
            <head>
              <meta charset="utf-8">
              <meta name="viewport" content="width=device-width, initial-scale=1">
              <title>{{E(title)}}</title>
              <style>
                body { font-family: system-ui, sans-serif; max-width: 32rem; margin: 3rem auto; padding: 0 1rem; }
                label { display: block; margin: 1rem 0; }
                form + form { margin-top: 2rem; }
                .error { color: #b00020; }
                .result strong { font-size: 1.5rem; }
              </style>
            </head>
            <body>
              <h1>{{E(title)}}</h1>
              {{body}}
            </body>
            </html>
            """, "text/html; charset=utf-8", statusCode: status);
}
