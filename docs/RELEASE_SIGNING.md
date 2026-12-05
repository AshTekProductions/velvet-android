# Release signing and installation

## Where the key lives

Gradle reads signing credentials from `%VELVET_SIGNING_PROPERTIES%`, or by default from `%USERPROFILE%\.velvet-signing\key.properties`. That location is outside the project, so the key can never be committed:

```properties
storeFile=C:/Users/<you>/.velvet-signing/velvet-release.jks
storePassword=...
keyAlias=velvet
keyPassword=...
```

A release keystore (RSA 4096, PKCS12, about 27 years' validity) and a random password were generated at that default location on the build machine. The folder's permissions were restricted to the current Windows user.

If the properties file is missing, the release build **fails**. There is no fallback to the debug key, and `Build_APK.bat` also rejects any APK signed with "Android Debug".

## Protect it

- **Back up** `velvet-release.jks` and `key.properties` to two offline places, for example an encrypted USB drive and a password manager. If you lose the key, you can never ship an update over an installed Velvet: users would have to uninstall, which deletes their data.
- Never email it, sync it to cloud storage unencrypted, or put it in the project folder.
- Certificate fingerprint of the current key (SHA-256): `1b1024ca779cde1ae87dddcf1b94f1aa44e43cca217333b4106f42c57396d460`

## Creating a new key (only if you have none)

```bat
keytool -genkeypair -v -keystore "%USERPROFILE%\.velvet-signing\velvet-release.jks" -storetype PKCS12 ^
  -alias velvet -keyalg RSA -keysize 4096 -validity 10000 -dname "CN=Velvet, O=Velvet"
```

Then write `key.properties` as shown above.

## Versioning and updates

`version: X.Y.Z+N` in `pubspec.yaml` sets versionName and versionCode. **Increase `N` for every release.** An update installs over the previous version, and keeps all data, only when it is signed with the same key and has a higher versionCode.

## Installing the APK

1. Copy `Releases\Velvet_vX.Y.Z.apk` to the phone, or run `adb install -r Releases\Velvet_vX.Y.Z.apk`.
2. On the phone, allow *Install unknown apps* for the file manager you are using.
3. Open the APK and install it. Velvet then works without the computer, and without internet. Later versions can also be installed from inside Velvet (Settings › Internet access & updates); see `docs/UPDATES.md`.
