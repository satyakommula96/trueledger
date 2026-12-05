# Publishing to Google Play

Pushing a release tag (`vMAJOR.MINOR.PATCH`) runs `.github/workflows/release.yml`.
Besides the GitHub release, the **Google Play** job uploads the signed Android
App Bundle (AAB) to Google Play.

The job is **skipped, not failed**, until the `PLAY_SERVICE_ACCOUNT_JSON`
secret exists, so releases keep working while Play is being set up.

## How versions map to Play

Play rejects an upload whose `versionCode` is not higher than every earlier
upload. The workflow derives it from the tag:

```
versionCode = MAJOR × 1,000,000 + MINOR × 1,000 + PATCH
v1.13.19  →  1013019
v2.0.0    →  2000000
```

- `versionName` (what users see) is the tag without the leading `v`.
- The `+N` in `pubspec.yaml`'s `version:` is **ignored** for releases.
- `MINOR` and `PATCH` must stay ≤ 999.
- Tags with a pre-release suffix (`v1.14.0-beta.1`) build normally but are
  **never uploaded** to Play.

If Play already has a build with a higher `versionCode` than this scheme
produces, uploads fail with *"Version code N has already been used"*. In that
case, bump the tag's major/minor so the computed code is higher.

## One-time setup

### 1. Create the app in Play Console

Google's API can only update an app that already exists. If TrueLedger is not
on Play yet:

1. Create the app in [Play Console](https://play.google.com/console) with the
   package name `com.satyakommula.TrueLedger`.
2. Enrol in **Play App Signing** and upload the first AAB **by hand**. Use the
   `*_signed.aab` from any GitHub release; it is signed with the upload key
   from the `ANDROID_KEYSTORE_BASE64` secret.

### 2. Create a service account

1. In [Google Cloud Console](https://console.cloud.google.com/), pick or
   create a project and enable the **Google Play Android Developer API**.
2. Go to **IAM & Admin → Service Accounts → Create service account**. It
   needs no Cloud roles.
3. Open the account, then **Keys → Add key → JSON**, and download the file.

### 3. Grant it access in Play Console

1. Go to **Users and permissions → Invite new users** and enter the service
   account's email (`…@….iam.gserviceaccount.com`).
2. Under **App permissions**, add TrueLedger and grant **Release to
   production, exclude devices, and use Play App Signing** and **Release apps
   to testing tracks**.
3. Send the invite. Access can take a few minutes to start working.

### 4. Add GitHub secrets and variables

In the repository, go to **Settings → Secrets and variables → Actions**:

| Kind     | Name                        | Value                                                          |
|----------|-----------------------------|----------------------------------------------------------------|
| Secret   | `PLAY_SERVICE_ACCOUNT_JSON` | Full contents of the JSON key file                             |
| Variable | `PLAY_TRACK`                | `internal` (default), `alpha`, `beta` or `production`          |
| Variable | `PLAY_RELEASE_STATUS`       | `completed` (default), `draft` or `inProgress`                 |
| Variable | `PLAY_USER_FRACTION`        | Staged-rollout share for `inProgress`, e.g. `0.1`              |

The existing signing secrets (`ANDROID_KEYSTORE_BASE64`,
`ANDROID_STORE_PASSWORD`, `ANDROID_KEY_PASSWORD`, `ANDROID_KEY_ALIAS`) are
still used to sign the bundle.

!!! tip "Start on the internal track"
    Leave `PLAY_TRACK` unset so releases land on **internal testing**, then
    promote them in Play Console. Switch to `production` once the pipeline
    has worked a few times.

!!! warning "Draft apps"
    While the app itself is still a draft in Play Console (never reviewed),
    Play only accepts `PLAY_RELEASE_STATUS=draft`.

## Release notes

The job fills in Play's "What's new" text (`en-US`, max 500 characters) from
the commit subjects since the previous tag. It drops `build(deps)`, `chore`,
`ci` and `test` commits, and falls back to "Bug fixes and improvements."

## Troubleshooting

| Error | Fix |
|-------|-----|
| `The caller does not have permission` | The service account has no access in Play Console (step 3), or the invite is still propagating. |
| `Package not found: com.satyakommula.TrueLedger` | The app doesn't exist in Play Console yet, or the first AAB hasn't been uploaded by hand (step 1). |
| `Version code N has already been used` | See [How versions map to Play](#how-versions-map-to-play). |
| `Only releases with status draft may be created on draft app` | Set `PLAY_RELEASE_STATUS=draft` until the app is published. |
| `APK signed with the wrong key` | `ANDROID_KEYSTORE_BASE64` doesn't match the upload key registered in Play App Signing. |
