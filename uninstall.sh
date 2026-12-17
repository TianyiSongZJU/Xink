#!/bin/zsh
set -euo pipefail
app=/Applications/Xink.app
if [[ -d "$app" ]]; then
  bundle_id=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Contents/Info.plist")
  [[ "$bundle_id" == com.songtianyi.xink ]] || { echo 'Bundle identifier mismatch; stopped.'; exit 1; }
  "$app/Contents/MacOS/Xink" --remove-credential
  /bin/rm -rf "$app"
else
  /usr/bin/security delete-generic-password -s com.songtianyi.xink.webdav -a jgy@oink 2>/dev/null || true
fi
echo 'Xink removed, including its Keychain credential. Oink was retained.'
