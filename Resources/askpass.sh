#!/bin/sh
# SSH_ASKPASS helper: prints the password from the environment.
# Used with SSH_ASKPASS_REQUIRE=force so ssh never opens a TTY prompt.
printf '%s\n' "$SB_PASS"
