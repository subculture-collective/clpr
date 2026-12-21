# Deep Linking Configuration Files

This directory contains configuration files for iOS Universal Links and Android App Links.

## Files

### apple-app-site-association

iOS Universal Links configuration. Required for opening the app from web links on iOS devices.

**Before deployment:**

- Replace `TEAM_ID` with your Apple Developer Team ID
- Update domain in your app's Associated Domains capability

### assetlinks.json

Lets the Android app `tv.clpr.app` open clip and playlist links. The fingerprint
is the app's release certificate, which is public. The app's manifest decides
which paths it takes, so nothing here lists them. If Google Play ever re-signs
the app, add Play's certificate beside this one.

## Deployment Requirements

Both files MUST be:

1. Served over HTTPS
2. Accessible at `/.well-known/` path
3. Served with `Content-Type: application/json`
4. Served without redirects
5. Accessible without authentication

## Testing

### iOS

```bash
curl -v https://clpr.tv/.well-known/apple-app-site-association
```

### Android

```bash
curl -v https://clpr.tv/.well-known/assetlinks.json
```
