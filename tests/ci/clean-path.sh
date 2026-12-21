#!/bin/bash
# shellcheck disable=SC2034  # variables are used by run.sh, which sources this file
# Sourced by run.sh. Defines the clean environment used for every CI install
# test: a scratch HOME and a minimal PATH, so tools preinstalled on GitHub
# macOS runners (Homebrew, Node, Python) are not picked up by mistake.

PIDE_CI_PATH="/usr/bin:/bin:/usr/sbin:/sbin"
PIDE_CI_HOME="${RUNNER_TEMP:?}/home"

# Variables kept from the runner environment; everything else is dropped.
PIDE_CI_KEEP="CI RUNNER_TEMP TMPDIR TERM USER LOGNAME GITHUB_ACTIONS GITHUB_WORKSPACE"
