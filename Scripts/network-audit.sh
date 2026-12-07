#!/usr/bin/env bash
# Static zero-network gate: fails if app sources reference networking APIs or frameworks.
# This is one layer of the audit (see docs/SECURITY.md); it does not replace traffic monitoring on device.
set -euo pipefail
cd "$(dirname "$0")/.."

PATTERN='URLSession|URLRequest|NSURLConnection|import Network\b|NWConnection|NWPathMonitor|import WebKit|WKWebView|SFSafariViewController|CFSocket|CFStream|import MultipeerConnectivity|CloudKit|NSUbiquitous|ubiquityIdentityToken|registerForRemoteNotifications|pushTokenUpdates|pushType: *.token|import Firebase|Crashlytics|Sentry|import AdSupport|ASIdentifierManager|Data\(contentsOf: *URL\(string'

if grep -rEn "$PATTERN" Sonaro SonaroWidgets SonaroWatch SonaroWatchWidgets --include='*.swift'; then
  echo "::error::Network-capable API referenced in app sources (zero-network policy)."
  exit 1
fi

# WatchConnectivity (owner-approved in 1.0 (11)) is the only device-to-device link, and only in the
# watch link files: commands, status and the explicit "Move to iPhone" transfer. Nowhere else.
if grep -rln 'import WatchConnectivity' Sonaro SonaroWidgets SonaroWatch SonaroWatchWidgets --include='*.swift'     | grep -vE '(Sonaro/Integrations/WatchLink/PhoneWatchLink\.swift|SonaroWatch/WatchPhoneLink\.swift)$'; then
  echo "::error::WatchConnectivity used outside the watch link files."
  exit 1
fi

if grep -rEn 'com\.apple\.developer\.(icloud|ubiquity)|aps-environment|com\.apple\.security\.network' --include='*.entitlements' . 2>/dev/null; then
  echo "::error::Network or iCloud entitlement present."
  exit 1
fi

echo "Zero-network static audit passed."
