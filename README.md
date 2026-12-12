# xlsx-sum

A proof of concept: how fast can we go from a problem statement to an app running in a fresh AWS
environment, deployed by a pipeline from a GitHub PR? See [BRIEF.md](BRIEF.md) for the full brief.

The app is deliberately trivial: sign in, upload an `.xlsx` file, pick a column, get its sum.

## Run locally

Needs the .NET 11 SDK.

```bash
dotnet test
dotnet run --project src/XlsxSum                       # http://localhost:5143
```

Sign in with `demo` / `throwaway`. That login is in `appsettings.Development.json`, so it only works in
Development. Anywhere else the app refuses to start until it is given its own credentials.

To reach the app from another machine, listen on all interfaces:

```bash
dotnet run --project src/XlsxSum -- --urls http://0.0.0.0:5143
```

## Run in a container

There is no Dockerfile; the .NET SDK builds the image. The container needs its own username and password hash:

```bash
dotnet run --project src/XlsxSum -- hash-password      # prompts, then prints a hash
dotnet publish src/XlsxSum /t:PublishContainer
docker run --rm -p 8080:8080 -e Auth__Username='<username>' -e Auth__PasswordHash='<hash>' xlsx-sum
```

Then open http://localhost:8080.

## What gets summed

Numeric cells in the chosen column of the **first** worksheet. Text (including numbers stored as
text), dates, booleans, errors and blanks are skipped. Formula cells use the result saved in the
file, so a formula that was never calculated by Excel is skipped too.

## Not done / would do next

- **HTTPS**, a domain and a certificate. Until then passwords cross the network unencrypted, so use a throwaway one.
- **Database, migrations, multiple users** and user management.
- **Login rate limiting** or lockout.
- **Persisted Data Protection keys.** They live in the container, so every deploy or restart signs users out. Running more than one task would also need them shared.
- **Limits on decompressed workbook size.** Uploads are capped at 10 MB, but a hostile file could expand to much more in memory.
- **More environments**, and per-PR preview environments.
- **Private subnets and NAT**, autoscaling, multiple tasks, and a WAF.
- **Monitoring and alerting** beyond CloudWatch logs.
- **Tighter least-privilege IAM** for the pipeline roles.
