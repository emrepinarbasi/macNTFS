# Third-party components · v1.0

## NTFS-3G 2026.9.28

Upstream: https://github.com/tuxera/ntfs-3g/releases/tag/2026.9.28

The app includes an NTFS-3G executable and macntfs-health, statically linked to libntfs-3g. These executables are GPL-2.0-or-later. Engine/health.c and Engine/fixture.c are also supplied under GPL-2.0-or-later. No GPL C code is linked into the Swift UI or helper executable; they communicate with the engine as a separate process.

Complete corresponding upstream source is included in `Vendor/source/ntfs-3g_ntfsprogs-2026.9.28.tgz`; all local C sources, the FUSE link-interface generator and build scripts are in this distribution. Source SHA-256: `350d9415c59f7c3fa74e23985ad2d56423c6a168337368f672e2e362d8f295c8`.

The GPL text is in `Vendor/licenses/NTFS-3G-GPL-2.txt`. Upstream copyright notices are preserved in the full source archive. Application distributions include this source material alongside the binaries.

## macFUSE library headers

Upstream: https://github.com/macfuse/library/tree/7a6cdd2b6e11071a706f4295aa931c65223ba953

Headers used to compile the external FUSE client are supplied, unmodified, in `Vendor/source/macfuse-library-7a6cdd2.tar.gz`, with full upstream source and notices. Archive SHA-256: `3d6c946d3775a7915f2c974b75612dc509e9f094864b9c1d729afd85c73936c8`. The library LGPL text is in `Vendor/licenses/macFUSE-library-LGPL-2.txt`.

## macFUSE 5.5.0 installer

For personal, noncommercial use, the application embeds the original signed macFUSE distribution image and license under Resources/Components. Review macFUSE-License.rtf for the full terms. The package is opened with macOS Installer upon user confirmation. The installer image is identical for both MacNTFS architectures. No macFUSE software is modified. Obtain the necessary prior written permission before any bundle with commercial software.

Official release: https://github.com/macfuse/macfuse/releases/tag/macfuse-5.5.0

## Original application and Apple SDK

Original Swift application/helper/core code uses the MIT license in LICENSE. Apple frameworks are system dependencies. No external Swift package is required. GPL and other upstream licenses override the MIT license for the explicitly identified engine/source files.
