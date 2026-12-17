# PiMac Imager

A native macOS app for backing up and restoring Raspberry Pi SD cards. Available in English and Slovak.

| Home screen | SD card selection and partition layout |
|:---:|:---:|
| ![Backup, restore, format and image preview options](docs/screenshots/home.png) | ![Selected SD card showing boot and Linux partitions](docs/screenshots/sd-card.png) |

- Back up an entire SD card to an `.img` or compressed `.img.gz` file with optional SHA-256 verification.
- Preview partitions and check an image before restoring it to a card.
- Format a card as FAT32, run diagnostics, and review transfer speeds and history.

**Requires macOS 15 Sequoia or later.** The universal app runs on Apple silicon (arm64) and Intel (x86_64) Macs.

## Install and run

1. Download the latest DMG from **Releases** and open it.
2. Drag **PiMacImagerNative.app** into **Applications** and launch it.
3. Insert an SD card, choose an operation, and check the card name and capacity before continuing.

**Restoring or formatting erases the selected card.** macOS may ask for permission to access the card.

### If macOS blocks the first launch

PiMac Imager uses an ad hoc signature and has not been notarized by Apple. If macOS says it cannot verify the developer or check the app for malicious software, follow these steps only if you trust the download.

1. Try to open **PiMacImagerNative.app** from **Applications**, then dismiss the warning.
2. Open **System Settings → Privacy & Security** and scroll down to **Security**.
3. Click **Open Anyway** next to the message about PiMacImagerNative.
4. Authenticate if prompted, then click **Open** to confirm.

If macOS reports that the app is damaged or contains malware, stop and [review Apple’s safety guidance](https://support.apple.com/en-us/102445).

## Build from source

With Xcode installed, run the following from the project directory.

```sh
bash scripts/package-mac.sh
```

The script runs the tests, builds the universal app, and writes a verified DMG and SHA-256 checksum to `.build/distribution/`.

## License

Copyright 2026 marttin-h

PiMac Imager is licensed under the [Apache License 2.0](LICENSE). See [NOTICE](NOTICE) for attribution.
