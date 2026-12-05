#!/usr/bin/env bash
# Static zero-network gate: fails if app sources reference networking APIs or frameworks.
# This is one layer of the audit (see docs/SECURITY.md); it does not replace traffic monitoring on device.
set -euo pipefail
cd "$(dirname "$0")/.."

PATTERN='URLSession|URLRequest|NSURLConnection|import Network\b|NWConnection|NWPathMonitor|import WebKit|WKWebView|SFSafariViewController|CFSocket|CFStream|import MultipeerConnectivity|CloudKit|NSUbiquitous|ubiquityIdentityToken|registerForRemoteNotifications|pushTokenUpdates|pushType: *.token|import Firebase|Crashlytics|Sentry|import AdSupport|ASIdentifierManager|Data\(contentsOf: *URL\(string'

if grep -rEn "$PATTERN" Sonaro SonaroWidgets --include='*.swift'; then
  echo "::error::Network-capable API referenced in app sources (zero-network policy)."
  exit 1
fi

if grep -rEn 'com\.apple\.developer\.(icloud|ubiquity)|aps-environment|com\.apple\.security\.network' --include='*.entitlements' . 2>/dev/null; then
  echo "::error::Network or iCloud entitlement present."
  exit 1
fi

echo "Zero-network static audit passed."
