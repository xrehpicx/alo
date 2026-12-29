# Security and privacy

## What alo can access

alo needs one macOS permission, and offers a second:

- **Microphone.** Audio is captured only while you hold the hotkey or during a hands-free take. It is transcribed in memory. While `history` is on, the audio of each dictation is also kept on this Mac for 24 hours so a take that came out wrong can be heard again, then deleted. With `history` off, while Ambient is on Privacy Mute, or while Ambient is encrypted with Touch ID (`ambientEncryptWithSecureEnclave`), no dictation audio is written to disk; a clip still being encoded when one of these takes effect is discarded.
- **Accessibility** (optional; System & App Protection Override from macOS 27.3). Without it, macOS hands alo only its own shortcuts, and your words are copied for you to paste. With it, four things are possible:
  - Watching for the hotkey with an event tap. alo only reacts to its hotkey, Space while the hotkey is held, and Esc while recording, and does not record other keys.
  - Asking which element has focus, to decide between pasting and copying.
  - Reading the text visible in the front window when you start dictating, to pick out names and terms to listen for (screen context). The text is kept in memory for that one dictation and is never written to disk, logged, or sent anywhere. Turn it off with `yap config set screenContext false`.
  - Sending ⌘V, and Return when auto-send is on.

For Electron apps (Slack, VS Code, Discord…), alo asks the app to build its accessibility tree so its text can be read; this is the same switch screen readers use.

## What alo stores

| Path | Contents |
| --- | --- |
| `~/.config/yap/config.json` | Your settings (permissions `0600`) |
| `~/Library/Application Support/yap/history.jsonl` | Transcripts, unless `history` is off (permissions `0600`) |
| `~/Library/Application Support/yap/dictation-audio/` | The audio of each dictation in the history, as plain (unencrypted) AAC, unless `history` is off, Ambient is on Privacy Mute, or Ambient is encrypted with Touch ID. A clip is deleted after 24 hours, when its history entry is deleted, or when the history is cleared; the oldest go early if the folder passes 250 MB (folder `0700`, files `0600` from the moment they are created). alo never follows a symbolic link in place of this folder or of a clip |
| `~/Library/Application Support/yap/learned.json` | Candidate spelling corrections from edit learning, unless `learnFromEdits` is off (permissions `0600`) |
| `~/Library/Application Support/yap/phone-sync-devices.json` | Paired iPhones, with a SHA-256 of each one's token (permissions `0600`). iPhone Sync is encrypted with keys derived from that hash, so treat this file as a secret. alo never follows a symbolic link in its place |
| `~/Library/Application Support/yap/compute-servers.json` | Paired Linux servers, with each one's token (permissions `0600`). Treat this file as a secret |
| `~/Library/Logs/yap/yap.log` | Timings and events, without transcript text unless `debug` is enabled (rotated at 5 MB, permissions `0600`) |
| `~/Library/Application Support/FluidAudio/Models/` | Downloaded speech models, including the small model used for screen context |

## Network

alo makes three optional, transparent network requests:
- **Model downloads** from Hugging Face on first use or after switching models.
- **Release update checks** against GitHub Releases (`checkForUpdates`, enabled by default; turn off in Settings or with `yap config set checkForUpdates false`). Updates are verified by SHA-256 and pinned Apple-notarized Developer ID code signature before installation.
- **`alo os` for a paired Pebble**, from the GitHub Releases of `alo os`, only after you press Install or Update on the page of the watch. See [Watch](#watch).

There is no telemetry, analytics, or cloud transcription. Your audio and transcripts never leave your own devices.

## iPhone Sync

Between a Mac and an iPhone that both support it, everything a paired iPhone sends and is told is encrypted and authenticated (ChaCha20-Poly1305, with keys derived from the pairing's token by HKDF-SHA256), each request is accepted once, and the token itself is no longer sent. Once a pairing has been encrypted, both sides refuse to go back to plain HTTP, also after a restart: each writes that down before it relies on it, and stops syncing if it cannot. An unencrypted refusal never makes the iPhone forget such a pairing, since anyone on the network could send one. The price is that unpairing on the Mac does not remove the Mac from the iPhone: sync stops with a message, and it is unpaired there by hand. What it does not cover:

- Pairing itself is plain HTTP, and so is all of iPhone Sync with an iPhone or Mac on an older version. Someone recording the network then sees the token, and with it can read what is encrypted later. After updating both sides, pair again on a network you trust to get a token nobody has seen.
- Which endpoint is asked for, when, and how large it is stay visible.
- There is no forward secrecy: someone who later gets hold of the token, or of `phone-sync-devices.json`, can read traffic recorded before.

## alo Server

`yap server` lets a Linux machine of yours transcribe and polish for a paired iPhone, and write meeting titles and briefs for a paired Mac. It uses the same encryption as iPhone Sync, and nothing else: it has no unencrypted mode, never takes a token in the clear, and pairs only after a person says on both ends that the same four digits are shown.

- It answers the compute routes alone. Sync, history, photos, logs and every other route get 404 from the request's header, without the body being opened.
- Audio and text are held in memory until they are answered. Its log has routes, statuses, counts and times. On disk are its key, its settings and its paired devices (`~/.config/yap/server`, `0600`). A device's token hash in there is as secret as the token.
- It answers private and Tailscale addresses only. That is no reason to forward its port.
- It cannot vouch for the model servers behind it. Those in `docker/yap-server` have no log, no port and no way to the internet. One you bring yourself may log what it is sent.
- While Privacy Lock is on, neither the iPhone nor the Mac sends it anything unless that was allowed in settings, and settings that cannot be read allow nothing.
- What the limits of iPhone Sync say about visible endpoints and sizes, and about forward secrecy, holds here too.

## Watch

A Pebble with `alo os` pairs with one user: a number is compared on both screens, and the key that comes of it stays in the Keychain of the iPhone and goes to paired Macs over iPhone Sync, sealed once more from device to device. Everything said to and by the watch after that is encrypted and authenticated (AES-GCM). With `alo os` 0.2 or later each session has forward secrecy (X25519), and Yap never goes back to the older version with a watch that had it.

- Yap keeps what the watch says about the day on the iPhone only, and takes nothing in while Privacy Lock or Ghost Mode is on, or Ambient is off or paused. Nothing of it is logged or made up for later.
- **What you say into the watch** becomes one of your dictations. Only you can start it, on the watch, and a red bar shows on it. The audio is decoded and transcribed on your own iPhone or Mac, held in memory only, and never saved. Privacy Lock or Ghost Mode coming on at any point before it is written down, or a flick of the wrist, throws all of it away.
- **The watch only listens by itself** if you turn on *Listen With the Watch*, per device, and then only while Ambient is on and that device cannot hear you: you walked away from the iPhone, or the Mac has no microphone. Yap tells the watch to stop the moment Privacy Lock, Ghost Mode or a pause comes on, and drops whatever arrives after that. A red dot shows on the watch while it may listen.
- **The watch cannot notice somebody nearby in Ghost Mode.** Only your iPhone or Mac can, and while the watch listens they may be in another room.
- On a Mac, `~/Library/Application Support/yap/watch/` has which watch it is and its state, and never the key.
- Firmware is written only to a board that Yap knows and that both the watch and the file name themselves, and only if its release is signed (below).
- Watchfaces (`.pbw`) are programs. Install those you trust.
- The watch's clock and its watchfaces use the Pebble Protocol, whose only protection is the encryption of the Bluetooth link.
- A stolen watch key opens new sessions. Forget the watch and pair it again to replace it.

### Signed releases of `alo os`

Each release has `SHA256SUMS`, one line per file with its SHA-256 in hex, two spaces and its name, and `SHA256SUMS.sig`: an Ed25519 signature (RFC 8032, no prehash, no context) over the exact bytes of `SHA256SUMS`. It is the 64 raw bytes and nothing else, no Base64 and no line break.

Yap has the public key built in (`AloReleaseKey.swift`):

```
8f8f188334616b3f16d8b11f3635f04cc9ddfc5d9d3d131fdc9bd238ad9a56ff
```

It checks the signature before it reads a line of the list, and the list before it uses a file. If the signature is missing, has another length or does not fit, nothing is downloaded and nothing is sent to the watch. Taking over the place the releases are at is therefore not enough to install anything.

- The private key is in `~/.alo-signing/alo-os-ed25519.key` on the machine that makes the releases, 32 bytes, mode `0600`. It belongs in no repository, CI secret or chat. **Keep a copy offline:** without it, no release can be signed that the apps already out there accept.
- `swift scripts/sign-alo-os-manifest.swift <folder>/SHA256SUMS` checks every file on the list, signs it, and checks the result with the key in the app.
- A signature says who made a release, not that it is the newest. Somebody who controls the downloads could offer an older signed one. Yap never replaces an `alo os` with one that is not newer, but a watch that still has PebbleOS would get it.
- There is one key and no way to revoke it but an update of Yap.

To check a release without Yap:

```sh
printf 302a300506032b65700321008f8f188334616b3f16d8b11f3635f04cc9ddfc5d9d3d131fdc9bd238ad9a56ff | xxd -r -p > key.der
openssl pkeyutl -verify -pubin -inkey key.der -keyform DER -rawin -in SHA256SUMS -sigfile SHA256SUMS.sig   # OpenSSL 3
shasum -a 256 -c SHA256SUMS
```

## Reporting a vulnerability

Please report security issues privately via [GitHub's private vulnerability reporting](https://github.com/xrehpicx/alo/security/advisories/new) rather than a public issue. You will get a reply within a week.
