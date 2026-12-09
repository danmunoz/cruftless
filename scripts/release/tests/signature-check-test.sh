#!/usr/bin/env bash

set -euo pipefail

RELEASE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
test_root="$(mktemp -d "${TMPDIR:-/tmp}/cruftless-signature-test.XXXXXX")"
trap 'rm -r "$test_root"' EXIT

# shellcheck source=scripts/release/common.sh
source "$RELEASE_ROOT/scripts/release/common.sh"

mkdir "$test_root/bin"
cat > "$test_root/bin/codesign" <<'EOF'
#!/usr/bin/env bash
# The authority line comes first, followed by enough output to fill a pipe.
case "$FAKE_CODESIGN_MODE" in
	developer-id) echo 'Authority=Developer ID Application: Example (TEAM123456)' ;;
	*) echo 'Authority=Apple Development: Example (TEAM123456)' ;;
esac
yes 'Padding=0123456789abcdef0123456789abcdef' | head -n 20000
EOF
chmod +x "$test_root/bin/codesign"
PATH="$test_root/bin:$PATH"

FAKE_CODESIGN_MODE=developer-id has_developer_id_signature /unused ||
	{ echo "expected a Developer ID signature to be detected" >&2; exit 1; }

if FAKE_CODESIGN_MODE=development has_developer_id_signature /unused; then
	echo "expected a non-Developer ID signature to be rejected" >&2
	exit 1
fi

# Helper checks: a stub codesign that reports per-mode details for the helper.
cat > "$test_root/bin/codesign" <<'EOF2'
#!/usr/bin/env bash
case "$FAKE_HELPER_MODE" in
	valid | wrong-identifier | no-runtime | no-timestamp | no-authority | wrong-team) ;;
	*) exit 1 ;;
esac
[[ "$FAKE_HELPER_MODE" == wrong-identifier ]] && echo 'Identifier=com.example.other' || echo 'Identifier=com.danmunoz.Cruftless.cli'
if [[ "$FAKE_HELPER_MODE" == wrong-team && "${!#}" == */Contents/Helpers/cruftless ]]; then echo 'TeamIdentifier=OTHERTEAM1'; else echo 'TeamIdentifier=TEAM123456'; fi
[[ "$FAKE_HELPER_MODE" == no-authority ]] && echo 'Authority=Apple Development: Example (TEAM123456)' ||
	echo 'Authority=Developer ID Application: Example (TEAM123456)'
[[ "$FAKE_HELPER_MODE" == no-runtime ]] || echo 'CodeDirectory v=20500 flags=0x10000(runtime)
Runtime Version=27.2.0'
[[ "$FAKE_HELPER_MODE" == no-timestamp ]] || echo 'Timestamp=Dec 8, 2026 at 4:00:00 PM'
EOF2
chmod +x "$test_root/bin/codesign"

helper_app="$test_root/Cruftless.app"
mkdir -p "$helper_app/Contents/Helpers"

# die exits the shell, so each negative case runs in a subshell.
expect_helper_failure() {
	local mode="$1" fragment="$2" output
	if output="$(FAKE_HELPER_MODE="$mode" bash -c 'source "$1"; verify_signed_helper "$2"' _ "$RELEASE_ROOT/scripts/release/common.sh" "$helper_app" 2>&1)"; then
		echo "expected helper check to fail for: $mode" >&2
		exit 1
	fi
	grep -Fq "$fragment" <<<"$output" || { echo "unexpected message for $mode: $output" >&2; exit 1; }
}

expect_helper_failure valid "lacks an executable helper"

printf '#!/bin/sh\n' > "$helper_app/$HELPER_RELATIVE_PATH"
expect_helper_failure valid "lacks an executable helper"

chmod +x "$helper_app/$HELPER_RELATIVE_PATH"
expect_helper_failure wrong-identifier "helper identifier is not"
expect_helper_failure no-authority "helper lacks Developer ID"
expect_helper_failure wrong-team "does not match the app team"
expect_helper_failure no-runtime "helper lacks hardened runtime"
expect_helper_failure no-timestamp "helper lacks a secure timestamp"
FAKE_HELPER_MODE=valid verify_signed_helper "$helper_app" ||
	{ echo "expected a valid helper to pass" >&2; exit 1; }

# The bundled skill is required.
if bash -c 'source "$1"; verify_bundled_skill "$2"' _ "$RELEASE_ROOT/scripts/release/common.sh" "$helper_app" 2>/dev/null; then
	echo "expected a missing skill file to be rejected" >&2
	exit 1
fi
mkdir -p "$helper_app/Contents/Resources/skills/cruftless-xcode-android-cleanup"
: > "$helper_app/Contents/Resources/skills/cruftless-xcode-android-cleanup/SKILL.md"
verify_bundled_skill "$helper_app" || { echo "expected the skill file to pass" >&2; exit 1; }

# Universal check: the helper must carry both architectures.
cat > "$test_root/bin/lipo" <<'EOF2'
#!/usr/bin/env bash
case "$2" in
	*/Contents/Helpers/cruftless) echo "$FAKE_HELPER_ARCHS" ;;
	*) echo 'arm64 x86_64' ;;
esac
EOF2
chmod +x "$test_root/bin/lipo"
mkdir -p "$helper_app/Contents/MacOS"
cat > "$helper_app/Contents/Info.plist" <<'EOF2'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>Cruftless</string></dict></plist>
EOF2
FAKE_HELPER_ARCHS='arm64 x86_64' verify_universal_app "$helper_app" ||
	{ echo "expected a universal helper to pass" >&2; exit 1; }
if FAKE_HELPER_ARCHS='arm64' bash -c 'source "$1"; verify_universal_app "$2"' _ "$RELEASE_ROOT/scripts/release/common.sh" "$helper_app" 2>/dev/null; then
	echo "expected a single-arch helper to be rejected" >&2
	exit 1
fi

rm_helper_app="$test_root/NoHelper.app"
mkdir -p "$rm_helper_app/Contents/MacOS"
cp "$helper_app/Contents/Info.plist" "$rm_helper_app/Contents/Info.plist"
if out="$(FAKE_HELPER_ARCHS='arm64 x86_64' bash -c 'source "$1"; verify_universal_app "$2"' _ "$RELEASE_ROOT/scripts/release/common.sh" "$rm_helper_app" 2>&1)"; then
	echo "expected a missing helper to fail the universal check" >&2
	exit 1
fi
grep -Fq "lacks an executable helper" <<<"$out" || { echo "unclear missing-helper message: $out" >&2; exit 1; }

echo "signature checks passed"
