#!/bin/bash
# English-named entry point. It runs the installer; its messages are in Spanish.
exec bash "$(dirname "$0")/Instalar.command" "$@"
