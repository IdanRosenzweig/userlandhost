#!/usr/bin/env bash
# shows the tests that the boot hook ran, and as whom
echo "boot hook ran as $(id -un)" > /run/boot_hook 2> /dev/null || true
