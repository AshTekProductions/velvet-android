# Backup format (`Velvet_Backup_YYYY-MM-DD.velvet`)

Backups are portable and password-protected. They are **not** tied to the phone's keys, so they restore on another compatible Android phone.

## Envelope (binary, big-endian)

| Bytes | Field |
|---|---|
| 8 | magic `VELVETBK` |
| 1 | format version (`1`) |
| 1 | KDF id (`1` = PBKDF2-HMAC-SHA256) |
| 4 | iterations (600,000 when written; accepted range 100,000–5,000,000) |
| 16 | random salt |
| 12 | random nonce |
| n | AES-256-GCM ciphertext and 128-bit tag. The 42-byte header is authenticated as associated data. |

The envelope uses standard JCA primitives (`security/BackupCrypto.kt`); no custom cryptography is involved. Passwords must be at least 8 characters. Velvet cannot recover a forgotten password.

## Plaintext (UTF-8 JSON, up to 16 MiB)

```json
{
  "format": "velvet-backup", "version": 1, "createdAt": 1764331200000,
  "appVersion": "1.0.0", "includesLearning": true,
  "sections": {
    "app":       { "...AppSettings" },
    "wellbeing": { "...check-in and aftercare options" },
    "safety":    { "sessionLimitMinutes": 30, "intensityCapPercent": 60, "dailyLimitMinutes": null },
    "profiles":  [ { "id": 2, "name": "Raven", "emblem": "raven", "colour": "violet",
                     "preferences": { }, "boundaries": { }, "minimalSessionView": true,
                     "learning": [ { "kind": "liked", "style": "high", "...": "..." } ] } ],
    "sessions":  [ { "id": "uuid", "name": "Slow Burn #12", "profileId": 2, "samples": [0, 12, 30], "...": "..." } ]
  }
}
```

Each section is present only when it was selected. Profiles are selected individually.

Since 1.3.0 two optional keys may appear, and backups without them (from earlier versions) restore unchanged:
- a session may have `"channels": [ { "label": "Motor 1", "peakPercent": 60, "averagePercent": 30, "samples": [ ... ] }, ... ]` (2 to 8 entries, each with exactly as many samples as the session);
- a learning event may have `"motorCount": 2` (1 to 8).

The format version stays 1. Older Velvet versions ignore both keys when restoring.

## Import rules

1. The file is read through the Storage Access Framework, up to 16 MiB plus the header. No broad file access is requested.
2. Velvet decrypts the file. A wrong password or tampering fails authentication, and nothing is changed.
3. It parses and validates **every** field: types, ranges, sample counts, name uniqueness, and section sizes (24 profiles, 2,000 events per profile, 20,000 sessions).
4. The user chooses which sections and profiles to restore.
5. **One transaction** applies the selection. Any failure rolls back everything.
   - Safety limits: each field keeps the stricter of the current and imported values. Restoring never loosens them.
   - Profiles replace a profile with the same name or are added as new ones. Learning data replaces that profile's learning. Session history is merged by session id, and profile links are remapped.
   - No device is contacted, and no session starts.
