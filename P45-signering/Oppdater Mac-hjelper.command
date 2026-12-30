#!/bin/bash
cd "$(dirname "$0")" || exit 1
exec /usr/bin/python3 ./p45_signering.py oppdater
