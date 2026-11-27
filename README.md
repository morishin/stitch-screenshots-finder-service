# stitch-screenshots-finder-service

A macOS Finder Service and CLI that stitches vertically scrolled screenshots
into one tall image, like [Tailor](https://apps.apple.com/app/id926653095) does
on iPhone. Select the screenshots in Finder, right-click, and get one long
screenshot.

<img src="docs/demo.png" width="600" alt="Three screenshots of a scrolled Settings screen stitched into one">

- Finds the overlap between consecutive screenshots automatically
- Keeps the fixed header (status bar, navigation bar) from the first screenshot
  and the fixed footer (tab bar, toolbar) from the last one, and drops them in
  between
- Orders the screenshots by file creation date (oldest first), so the order you
  select them in doesn't matter
- Fails with an error instead of writing a broken image when two screenshots
  don't overlap
- The output is written next to the screenshots; the originals are never
  modified
- No dependencies: a single Swift binary using CoreGraphics

## Requirements

- macOS 13 or later
- Swift 6 toolchain to build it (Xcode 16 or later, or the Command Line Tools:
  `xcode-select --install`)

## Install

```sh
git clone https://github.com/morishin/stitch-screenshots-finder-service.git
cd stitch-screenshots-finder-service
make install
```

This installs:

- `~/.local/bin/screenshot-stitch` (change with `make install PREFIX=/usr/local`)
- `~/Library/Services/Stitch Screenshots.workflow`

The Service looks for the binary in `~/.local/bin`, `/opt/homebrew/bin` and
`/usr/local/bin`. If it can't find it, it shows a notification telling you so.

If the Service doesn't show up in Finder's right-click menu right away, restart
Finder:

```sh
killall Finder
```

If it's still hidden, check System Settings → Keyboard → Keyboard Shortcuts →
Services and make sure **Stitch Screenshots** is enabled there.

## Usage

### Finder

Select two or more screenshots in Finder, right-click, and choose **Stitch
Screenshots**. It shows up directly in the context menu, or — if you have many
Services installed — under the "Services" submenu instead.

<img src="docs/finder-menu.webp" width="450" alt="Stitch Screenshots in Finder's right-click menu">

The result is saved next to the oldest screenshot as
`Stitched <date>.png` and revealed in Finder. If it fails, a notification says
why (for example, which two screenshots don't overlap).

### CLI

```sh
screenshot-stitch IMG_0001.PNG IMG_0002.PNG IMG_0003.PNG
screenshot-stitch -o out.png --keep-order a.png b.png c.png
```

| Option | |
|---|---|
| `-o PATH` | Output path. Default: `Stitched <date>.png` next to the first image |
| `--keep-order` | Use the argument order instead of sorting by creation date |
| `-v` | Print which rows of each image were used |

It prints the output path on success. If no overlap is found between two
consecutive images, nothing is written and it exits with an error naming the
two images.

### Tips

- Scroll so that consecutive screenshots share at least a couple of lines of
  content. More overlap is fine.
- All screenshots must have the same width (take them on the same device in
  the same orientation).

## How it works

Each row is reduced to a gray-level signature (128 column blocks, ignoring the
side margins where the scroll indicator appears). For each consecutive pair:

1. Rows identical at the same position in both images at the top and bottom
   are treated as the fixed header and footer.
2. For every vertical shift, the scrolling area of the lower image is compared
   with the upper one; the shift with the longest contiguous band of matching
   rows wins. Only rows with detailed content such as text count: flat-color
   rows, rows identical to the one above (inside solid buttons) and rows with
   only a few edges (rounded corners and separators of list sections) look the
   same everywhere. Mismatches at the ends of
   the band, such as content fading out under a translucent bar, are fine.
   A band shorter than about two lines of text is accepted only when it scores
   at least 4x better than any other shift.
3. The images are cut in the middle of the matching band, where both are
   identical, so the seam is invisible.

Limitations: content that repeats exactly (e.g. identical list cells) can be
aligned to the wrong repetition. Screenshots recompressed as JPEG (e.g. sent
through a chat app) haven't been tested much.

## Development

```sh
make test       # swift test
make build      # release build
make workflow   # regenerate the workflow after editing scripts/service.sh
```

The Finder Service is an Automator workflow whose shell script is
`scripts/service.sh`; `scripts/build_workflow.py` embeds it into
`Stitch Screenshots.workflow`.

The tests include real screenshots taken on the iOS Simulator; see
[`Tests/StitchCoreTests/Fixtures`](Tests/StitchCoreTests/Fixtures).

## Uninstall

```sh
make uninstall
```

## License

[MIT](LICENSE)
