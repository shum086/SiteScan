# SiteScan: iPhone LiDAR site measure app (personal use)

Main flow: **press SCAN › camera opens with live LiDAR mesh › record while you walk › Stop › coloured 3D model**, then measure, export and PDF.

Tabs: **Scan · 3D · Room · Measure · PDF** (projects open from the folder button on Scan). Everything auto-saves on the phone.
Built only with Apple's free frameworks (SwiftUI, RoomPlan, ARKit, SceneKit, PDFKit). No paid parts.

| Tab | What it does |
|---|---|
| Projects | Make a site (name, address, client, date). Add rooms. Your name/company for the report. |
| Scan | LiDAR room scan (Apple RoomPlan) → 2D plan in mm, ceiling height, floor area. Free-form LiDAR **mesh scan** for objects/details → OBJ, PLY, STL, USDZ. Photos + notes per room. |
| Measure | Tap-to-measure tape (point A → point B), name it, saved in mm. |
| 3D | Spin/zoom the scanned room. Share the USDZ 3D file. |
| PDF | A4 report: cover, room list, 2D plan with mm dimensions, wall / door / window tables (with sill heights), tape measurements, notes, photos. Save to Files or send by WhatsApp/email. |

## Install on your iPhone from a Windows PC (no Mac)

**One-time setup (about 30 min)**
1. On the PC install **iTunes** and **iCloud** from apple.com (not the Microsoft Store versions).
2. Install **Sideloadly** from https://sideloadly.io
3. iPhone: Settings › Privacy & Security › **Developer Mode** › On (phone restarts, tap Turn On).

**Get the app**
4. GitHub › your *SiteScan* project › **Actions** › newest green ✓ build › download **SiteScan-ipa** › unzip → `SiteScan.ipa`.
5. Plug the iPhone into the PC with a cable. Tap **Trust** on the phone.
6. Open Sideloadly › drag `SiteScan.ipa` in › type your Apple ID › **Start**. Enter the 6-digit code Apple sends.
7. iPhone: Settings › General › **VPN & Device Management** › tap your Apple ID › **Trust**.
8. Open **SiteScan**. Allow camera.

**Every 7 days** (free Apple ID limit): repeat step 5-6. Your projects stay.
A paid Apple Developer account (US$99/yr) makes it last 1 year.

## Accuracy note
LiDAR/RoomPlan is good for survey and planning (about ±1–2 cm). Check critical sizes (carpentry niches, appliance slots, glass) with a laser or tape before fabrication.

## For developers
`project.yml` (XcodeGen) generates the Xcode project. GitHub Actions (`.github/workflows/build.yml`) builds an unsigned IPA on macOS. iOS 17+, LiDAR device needed for Scan.

## Web app
`web/index.html` is the SiteScan web app (three.js + jsPDF, open source). On the iPhone: Projects › your project › **Export for SiteScan web app** › send the `.sitescan.json` file to your PC, then drop it into the web app's Import tab. It also opens OBJ / GLB / PLY / STL mesh files.
