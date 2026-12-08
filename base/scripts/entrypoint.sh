#!/bin/sh
# One image, two roles, selected by ULH_ROLE (default gateway).

set -e

case "${ULH_ROLE:-gateway}" in
    instance)
        exec /usr/local/bin/userlandhost-instance-init
        ;;
    gateway | *)
        exec /usr/local/bin/userlandhost-gateway-init
        ;;
esac
