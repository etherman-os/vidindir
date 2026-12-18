# Vidindir

Save a media link now and decide later whether to keep the video or just the audio.
Vidindir is a native SwiftUI app for macOS 15 and later. Your links, collections
and download history live on your Mac.

**[Download the v0.0.4 preview for Apple silicon and Intel](https://github.com/etherman-os/vidindir/releases/download/v0.0.4/Vidindir-0.0.4-macOS-universal2-developer-preview.dmg)** · [Release notes](https://github.com/etherman-os/vidindir/releases/tag/v0.0.4) · [Build from source](#build-from-source)

Already using Vidindir? Choose **Vidindir → Check for Updates…**. In this
preview, each download checks for a new file before showing success. If a
file goes missing later, open **History** and choose **Download Again**.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/add-link-dark.png">
  <img src="Docs/Images/add-link.png" width="540" alt="Add Link with a sample ferry recording, Review Later selected and MP4 output to Downloads">
</picture>

## Get started

Open the disk image and drag Vidindir to Applications. The preview is ad-hoc
signed. If macOS blocks the first launch, verify where you got the app before
using **System Settings → Privacy &amp; Security → Open Anyway**.

The download engine uses [Homebrew](https://brew.sh) to install and maintain
[yt-dlp](https://github.com/yt-dlp/yt-dlp), FFmpeg and Deno. Choose **Prepare
Engine** if prompted. You can save links while the engine is unavailable.

## Save a link or download a file

1. Press <kbd>⌘L</kbd> and paste one or more links. <kbd>⇧⌘V</kbd> opens Add Link with the clipboard contents.
2. Choose **Review Later**, **All Media only** or a collection.
3. Choose **Save Link Only** to keep the link without downloading anything. For a file, check the folder and choose **Download MP4** for video or **Download MP3** for audio. You can start while the preview loads.
4. Follow the queue in **Active**. Open **History** and choose **Show in Finder** to locate a finished file.

**All Media** contains every saved link. **Review Later** is a subset you can
sort through. **Mark as Reviewed** or adding a link to a collection takes it
off that list. The link stays in All Media and any files stay on disk.

Vidindir checks the output of each download before marking it complete.
Downloading again keeps existing files and uses a name like `Recording (2).mp4`.
A collection download skips a file only when it can verify a matching copy in
the chosen folder, including the requested video quality.

## Troubleshooting the preview

| What you see | What to do |
| --- | --- |
| A link is saved but there is no file | Select the link and choose **Download**. Saving a link alone creates no file. |
| A file in History is missing | Check whether you moved it. Choose **Download Again** to make a new copy. |
| A download stopped | Open **Needs Attention**, check the details and choose **Try Again** after fixing the cause. |
| The download button is unavailable | Choose a writable folder and check **Settings → Engine**. Use **Prepare Engine** for missing tools or **Repair Engine** for unhealthy ones. |
| A site stopped working | Choose **Update Engine Now** in Settings. Support varies by site and by the installed version of yt-dlp. |

Vidindir checks for engine updates daily while running. Packaged builds use
Sparkle to verify the signed app update feed and wait for active work to finish
before restarting. Running from source with `swift run` skips app updates.

## Privacy and supported links

Use public media you own or have permission to download. Vidindir does not
import browser cookies or bypass DRM. See the [yt-dlp site list](https://github.com/yt-dlp/yt-dlp/blob/master/supportedsites.md)
for examples. Individual links can still require sign-in or be unavailable.

No Vidindir account is required. Clipboard suggestions are optional. Loading
previews and downloading files contact the media source. Update checks contact
GitHub and Homebrew services. Vidindir has no ads or analytics.

## Build from source

Use macOS 15 or later and a Swift 6 toolchain.

```sh
git clone https://github.com/etherman-os/vidindir.git
cd vidindir
swift test
swift run Vidindir
```

To exercise the download engine, set `VIDINDIR_LIVE_TEST_URL` to an HTTP or
HTTPS link you control with both video and audio, then run `swift test`.
To build a local app and disk image in `dist/`, run `./Scripts/package_app.sh`
followed by `./Scripts/create_dmg.sh`.

## Contributing

Read the [contribution guide](CONTRIBUTING.md) or [report a bug](https://github.com/etherman-os/vidindir/issues).
Include your macOS and Vidindir versions, the source site and steps to reproduce.
Remove private links, tokens, cookies and personal paths from logs and screenshots.

[MIT license](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.md) · [etherman-os](https://github.com/etherman-os)
