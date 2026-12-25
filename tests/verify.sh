#!/usr/bin/env bash
set -euo pipefail

[[ $CLI_VERSION =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z][0-9A-Za-z.-]*)?$ ]]
if [[ $RUNNER_OS == Windows ]]; then
    CLI_PATH=$(cygpath -u "$CLI_PATH")
fi
# Check that PATH selects this installation even when a previous copy exists.
[[ -s $CLI_PATH ]]
[[ $(dirname "$(command -v postman-g)") -ef $(dirname "$CLI_PATH") ]]
postman-g --help
postman-g check tests/smoke.http
