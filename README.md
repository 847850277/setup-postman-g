# Set up postman-g

[![CI](https://github.com/847850277/setup-postman-g/actions/workflows/ci.yml/badge.svg)](https://github.com/847850277/setup-postman-g/actions/workflows/ci.yml)

Install the [postman-g CLI](https://github.com/847850277/postman-gpui/tree/main/crates/postman-cli)
in GitHub Actions to check HTTP requests and run HTTP + SQL end-to-end tests.
The prebuilt CLI also includes the Flow MCP server.

## Quick start

Add these two lines to a job's `steps` to install the latest stable CLI and see its commands.

```yaml
- uses: 847850277/setup-postman-g@v1
- run: postman-g --help
```

## Pin the CLI version

```yaml
- uses: 847850277/setup-postman-g@v1
  id: setup
  with:
    version: v0.1.7
```

`@v1` selects the action's major version. The optional `version` input selects
the CLI release. It defaults to `latest` and accepts tags like `v0.1.7` or
`v0.2.0-rc.1` when the release includes a binary for your runner.

| Output | Value |
| --- | --- |
| `steps.setup.outputs.version` | Resolved CLI tag, including the leading `v`, e.g. `v0.1.7`. |
| `steps.setup.outputs.path` | Absolute path to the executable, including `.exe` on Windows. |

Each invocation installs into a fresh directory under `RUNNER_TEMP` and adds
that directory to `PATH` for the rest of the job. The most recent install wins.
Use the `path` output to call an earlier one.

## Run an end-to-end test

Commit [`tests/smoke.http`](tests/smoke.http) with these assertions.

```http
### Health check
# @assert status == 200
# @assert jsonpath "$.status" == "ok"
GET http://127.0.0.1:8080/health.json
```

Save this workflow as `.github/workflows/e2e.yml`. It checks the request offline,
starts a local HTTP service, waits for readiness, then tests the response.
An assertion failure fails the job. The exit trap stops the service in either case.

```yaml
name: E2E
on: [push, pull_request]
permissions:
  contents: read

jobs:
  smoke:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - uses: 847850277/setup-postman-g@v1
        with:
          version: v0.1.7
      - run: postman-g check tests/smoke.http
      - name: Start the service and test the health endpoint
        shell: bash
        run: |
          mkdir -p "$RUNNER_TEMP/www"
          echo '{"status":"ok"}' > "$RUNNER_TEMP/www/health.json"
          python3 -m http.server 8080 --bind 127.0.0.1 --directory "$RUNNER_TEMP/www" &
          server=$!
          trap 'kill "$server" 2>/dev/null || true' EXIT
          curl -fsS --retry 10 --retry-connrefused --retry-delay 1 --max-time 2 \
            http://127.0.0.1:8080/health.json > /dev/null
          postman-g run tests/smoke.http
```

For your own service, replace the server command, readiness URL and request file.
Use `postman-g check` to validate a file or directory without making requests.

## Runners and verification

| Runner | Supported architectures | Tools |
| --- | --- | --- |
| Linux | x86_64 | Bash, curl, tar, sha256sum or shasum |
| macOS | Apple silicon and Intel (universal) | Bash, curl, tar, sha256sum or shasum |
| Windows | x86_64 | PowerShell 7 (`pwsh`) |

For `latest`, the action follows the [latest release redirect](https://github.com/847850277/postman-gpui/releases/latest)
once. It uses the resolved tag for both the archive and `SHA256SUMS`.
No GitHub token or REST API call is required. The installer rejects unsupported
runners, missing or duplicate checksums, invalid digests and unexpected archive
entries. It verifies SHA-256 before extracting the executable.

[MIT license](LICENSE)
