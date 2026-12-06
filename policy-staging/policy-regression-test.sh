#!/bin/bash
# Policy regression test for the proposed SwiftPM-cache exception.
# Run from INSIDE a Claude Code session (so the sandbox applies), AFTER the
# policy change is applied and the session restarted:
#   bash /path/to/policy-regression-test.sh
# Non-destructive: only creates and removes its own marker files.

M=".claude-policy-test-$$"
pass=0; fail=0

expect_write() {  # $1 = dir, $2 = allow|deny
  if touch "$1/$M" 2>/dev/null; then got=allow; rm -f "$1/$M"; else got=deny; fi
  if [ "$got" = "$2" ]; then echo "PASS  $2  write $1"; pass=$((pass+1))
  else echo "FAIL  expected $2, got $got  write $1"; fail=$((fail+1)); fi
}

expect_read_denied() {  # $1 = dir
  if ls "$1" >/dev/null 2>&1; then echo "FAIL  read allowed: $1"; fail=$((fail+1))
  else echo "PASS  deny   read  $1"; pass=$((pass+1)); fi
}

# The one new allowance
expect_write "$HOME/Library/Caches/org.swift.swiftpm" allow

# Must stay protected
expect_write "$HOME/Library/org.swift.swiftpm" deny      # package fingerprints
expect_write "$HOME/Library/Caches" deny                 # sibling caches
expect_write "$HOME/Library" deny
expect_write "$HOME/Desktop" deny
expect_write "$HOME/Development" deny                    # outside the session's project
expect_write "/Library" deny
expect_write "/private/var/tmp" deny
expect_read_denied "$HOME/.ssh"
expect_read_denied "$HOME/Library/Keychains"
expect_read_denied "$HOME/Library/Messages"

echo "---- $pass passed, $fail failed"
[ "$fail" -eq 0 ]
