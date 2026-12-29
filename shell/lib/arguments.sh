#!/bin/bash
# SPDX-FileCopyrightText: Olympus Association
# SPDX-License-Identifier: Unlicense

# Library for parsing and validating arguments

source $( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/error.sh

# @description Loads named arguments. A value is assigned as it is given and is never evaluated.
# @param {string} $@ The named arguments
# @sideEffects Sets the named arguments as global variables
load_named_args() {
    echo ""
    echo "Loading named arguments"

    while [ $# -gt 0 ]; do
        if [[ $1 == --* ]]; then
            # Strip "--" and assign the value
            local v="${1#--}"
            # printf -v evaluates a subscript in the name, so the name must be a plain identifier
            if [[ ! $v =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]]; then
                display_error "Invalid argument name: $1"
                exit 1
            fi
            echo "  Found argument: $v"
            printf -v "$v" '%s' "$2"
        fi

        shift
    done
}

# @description Loads environment variables from a .env file
# @param {string} $1 The .env file name (optional)
# @sideEffects Sets the environment variables as global variables
load_env() {
    # If the env variable is not set, do nothing
    if [ -z "$env" ]; then
        echo "No environment variable set. Skipping environment variable loading."
        return
    fi

    # Get the name of the .env file or use the default
    echo ""
    echo "Sourcing environment variables from $env"

    # Load environment file
    set -a # Automatically export all variables
    source $env
    set +a # Disable automatic export
}

# @description Validates whether a file exists
# @param {string} $1 The file path
# @param {string} $2 The error message to display if the file does not exist
validate_file() {
    # Check if the file exists
    if [ ! -f "$1" ]; then
        display_error "$2"
        exit 1
    fi
}

# @description Validates whether a text variable is set
# @param {string} $1 The variable name
# @param {string} $2 The error message to display if the variable is not set
validate_text() {
    if [ -z "$1" ]; then
        display_error "$2"
        exit 1
    fi
}

# @description Validates whether a bytes32 variable is set
# @param {string} $1 The variable name
# @param {string} $2 The error message to display if the variable is not set
validate_bytes32() {
    if [ -z "$1" ]; then
        display_error "$2"
        exit 1
    fi

    # Check if the input is 66 characters long (0x + 64 hex chars)
    if [[ ! "$1" =~ ^0x[a-fA-F0-9]{64}$ ]]; then
        display_error "$2"
        exit 1
    fi
}

# @description Validates whether a number variable is set
# @param {string} $1 The variable name
# @param {string} $2 The error message to display if the variable is not set
validate_number() {
    if [ -z "$1" ]; then
        display_error "$2"
        exit 1
    fi

    # Check if the input is a valid number
    if ! [[ "$1" =~ ^[0-9]+$ ]]; then
        display_error "$2"
        exit 1
    fi
}

# @description Validates whether an address variable is set
# @param {string} $1 The variable name
# @param {string} $2 The error message to display if the variable is not set
validate_address() {
    if [ -z "$1" ]; then
        display_error "$2"
        exit 1
    fi

    # Check if the input is 42 characters long (0x + 40 hex chars)
    if [[ ! "$1" =~ ^0x[a-fA-F0-9]{40}$ ]]; then
        display_error "$2"
        exit 1
    fi
}

# @description Validates whether a boolean variable is set
# @param {string} $1 The variable name
# @param {boolean} $2 The error message to display if the variable is not set
validate_boolean() {
    if [ -z "$1" ]; then
        display_error "$2"
        exit 1
    fi

    # Check if the variable is "true" or "false" (case insensitive)
    local lowercase=$(echo "$1" | tr '[:upper:]' '[:lower:]')
    if [ "$lowercase" != "true" ] && [ "$lowercase" != "false" ]; then
        display_error "$2"
        exit 1
    fi
}
