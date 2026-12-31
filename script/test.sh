#!/bin/bash
# The tests, and the format of the code
set -euo pipefail
cd "$(dirname "$0")/.."

swift test
swift format lint --strict --recursive Sources Tests Package.swift
echo "All is well"
