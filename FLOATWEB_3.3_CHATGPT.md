# FloatWeb 3.3 — ChatGPT browser suite

Working branch: `feature/floatweb-browser-suite-2026-12-31`

Base: `baseline/floatweb-3.2-working-2026-12-30`  
Base commit: `7e704d43078077a85247b701f70f36a5739f0a61`

## Browser additions

- Per-site desktop/mobile content mode, selected through `WKWebpagePreferences`.
- One custom font-family name input shared by the entire app and all websites; the setting is sent into nested and cross-origin iframe documents as well as the main page.
- Native FloatWeb UIKit text controls use the entered family when iOS or the app bundle has that font; websites receive the same CSS font-family name. A font name alone does not install or embed a missing .ttf/.otf file.
- Per-site text scale independent from the existing whole-page zoom.
- Built-in extension center: dark website mode, enhanced typography and popup protection.
- Reader overlay for text-focused reading.
- Translate current page to Vietnamese in a new tab.
- Save the current page as PDF into the existing Downloads library.
- Generate a QR code for the current page URL.

These are in-app WKWebView features. They are not installable Safari Web Extensions (.appex), and the project does not claim Safari Web Extension compatibility.

## Media / AirPlay scope

The baseline already observes media requests in page and iframe contexts and tracks HLS, direct media, DASH and MediaSource activity. Existing MSE relay intentionally accepts one unencrypted, multiplexed fMP4 SourceBuffer.

A page that separates audio and video into multiple SourceBuffers is still not supported by that relay. That is a known remaining compatibility gap, not a scanner miss. FairPlay/DRM is not decrypted or bypassed. The app respects website remote-playback restrictions. Do not treat a successful compile as proof of successful casting; test with the target iPhone and TV.

## Build

GitHub Actions workflow: `.github/workflows/floatweb-browser-suite.yml`

It builds directly from `FloatWeb-3.2-ChatGPT/`, packages an unsigned IPA, and uploads the artifact `FloatWeb-3.3-ChatGPT-unsigned-IPA`. Sign the IPA with ESign before installing.

## Test checklist

1. Open two ordinary sites and verify tab state is retained while switching.
2. Set desktop mode for one site; verify a different site remains in mobile mode.
3. Enter a font-family name in Menu → Tiện ích → Font chữ cho app + website; verify FloatWeb screens and several websites (including cross-origin video iframes) use that same family after reload.
4. Change text scale on two sites and verify the scale remains site-specific.
5. Toggle dark website mode and popup protection in the extension center.
6. Open and close Reader Mode on a long article.
7. Translate a page, save it as PDF, and generate a QR code.
8. Test AirPlay with a direct MP4, a captured HLS stream, a single-buffer unencrypted MSE stream, then a site with split audio/video MSE buffers. Record failures separately; the last case is currently expected to be unsupported.
