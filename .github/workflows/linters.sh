# shellcheck shell=bash
# shellcheck disable=SC2034
# The versions of the linters that CI and the checks before a pull request run,
# sourced by both. Updating one is a change of its own, with what its new
# version flags.
MARKDOWNLINT_CLI2_VERSION=0.24.2
# cspell and its extra dictionaries at the versions the VS Code extensions
# carry (Code Spell Checker 4.10.0, its Win32 2.1.3 and scientific terms
# 1.1.3), so that the command line and the editor report the same words;
# they move together with those extensions (emanspeaks, 2026-12-21).
CSPELL_VERSION=10.4.0
CSPELL_DICT_WIN32_VERSION=2.0.11
CSPELL_DICT_SCIENTIFIC_TERMS_US_VERSION=3.1.3
