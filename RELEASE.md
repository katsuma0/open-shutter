# Releasing Open Shutter

What App Store Connect asks for, filled in, and the steps only the owner can do. The listing text follows the README, so change both together.

## Before the first upload

1. Join the Apple Developer Program, US$99 a year. Nothing can go on the App Store without it.
2. In Xcode, pick your team under Signing & Capabilities for both targets, OpenShutter and OpenShutterWidgets. The project ships with no team set. Automatic signing registers `ca.katsuma.openshutter` and `ca.katsuma.openshutter.widgets` for you.
3. In App Store Connect, under Business, sign the Paid Apps agreement and fill in tax and banking if the app will cost money. A Canadian individual files a W-8BEN there. Apple is the merchant of record and handles the sales tax on each sale.
4. Merge to main, then turn on GitHub Pages: repo Settings, Pages, Deploy from a branch, `main`, `/docs`. The two URLs below start working a minute later.

## Upload

1. In Xcode, set the run destination to Any iOS Device (arm64), then Product, Archive.
2. In the Organizer, Distribute App, App Store Connect, Upload.
3. Each upload needs a higher build number. It's `CURRENT_PROJECT_VERSION` in the project, 1 now. The version the store shows is `MARKETING_VERSION`, 1.0. Both are set on each target, so change the app and OpenShutterWidgets together, or processing warns that the widget's version doesn't match.
4. Try the build through TestFlight on your own phone before you submit it.

## The listing

- Name: Open Shutter
- Subtitle: Manual camera, long exposures
- Category: Photo & Video
- Primary language: English (Canada)
- Copyright: 2026 and your name as it should appear
- Support URL: https://katsuma0.github.io/open-shutter/
- Privacy Policy URL: https://katsuma0.github.io/open-shutter/privacy.html
- Keywords: long exposure,slow shutter,manual,night,raw,proraw,iso,light trails,stars,astro,pro video,log,dslr
- Promotional text: Long exposures from 1 second to 30 minutes, RAW and ProRAW, and shutter, ISO, white balance and focus on dials. No account, no ads, nothing collected.

Description:

> Open Shutter is a manual camera for iPhone. Shutter, ISO, aperture and exposure sit on ruler dials, each on auto or locked, so shutter priority and ISO priority work the way they do on a camera.
>
> Night is one mode for everything slow. Pick a duration from 1 second to 30 minutes and the app stacks frames into one clean picture. Water, light trails, stars, northern lights, fireworks and light painting set themselves up. A 30 second exposure is thirty 1 second frames added together, which is what light does on a sensor anyway.
>
> Photos save as HEIF, JPEG, PNG or TIFF, with RAW or ProRAW beside them, at 12 or 48 MP. There's a histogram, zebras, false color, focus peaking, a focus magnifier, a level and grids. Video has manual exposure, HEVC, H.264 and ProRes, HDR, Apple Log and every stabilization mode the phone offers.
>
> The Camera Control and each volume button take a job you pick. There are three custom setups, C1 to C3, and a search field in Settings that finds any option by name.
>
> The gallery shows what you took with the app and leaves the rest of your library alone. Swipe up on a photo for its shutter, aperture, ISO, lens, a histogram and where it was taken. Edits go into Photos without losing the original.
>
> It collects nothing. No account, no analytics, no ads.
>
> It can't do everything Apple's camera does. Apple keeps its Night mode, Photographic Styles and Portrait rendering to itself, and manual exposure works on one lens at a time, so a lens change takes a beat. Long exposures plan for a tripod. Handheld works, but it won't beat Apple's on a shaky hand.
>
> It's made for iPhone 11 and later. The iPhone 18 Pro is the only one where it offers manual shutter speeds; on the others, long exposures are set as a duration.

## Availability

Under Pricing and Availability, turn off the Apple silicon Mac option and Apple Vision Pro. App Store Connect offers iPhone apps on both by default, whatever the project says, and this app is built around a phone's back lenses.

## App Privacy

Data Not Collected. The app has no server and no analytics. The map in a photo's details comes from Apple Maps, which Apple counts as its own service, not data the app collects.

## Age rating

Answer None or No to everything. It comes out at the lowest rating.

## Export compliance

Already answered in the build (`ITSAppUsesNonExemptEncryption` is NO), so App Store Connect won't ask.

## Screenshots

The app is iPhone only, so no iPad screenshots. App Store Connect wants the largest iPhone size, 1320 × 2868 at the time of writing; its screenshot page has the current list. The camera hides the status bar already, so screenshots come out clean. Five is plenty:

1. Photo mode with the readout line and the histogram, outdoors.
2. Manual with the shutter dial open.
3. A Night shot building, with the stack pill.
4. Settings, Shoot tab.
5. A photo in the gallery with the info panel up.

Take them on your phone, then scale each one on the Mac:

```bash
sips -z 2868 1320 IMG_0001.PNG --out shot1.png
```

## Notes for App Review

> Open Shutter is a camera app with manual controls. It needs a device with a camera and no account or setup.
>
> The volume buttons and the Camera Control take photos through AVCaptureEventInteraction (SwiftUI's onCameraCaptureEvent), the API Apple provides for camera apps. Which job each button does is set in Settings, Setup.
>
> Location is off until Location tags is turned on in Settings, Shoot. The photo library is asked for when the gallery first opens; with limited access the gallery shows the photos the app is allowed to see.
>
> To see a long exposure: switch to Night, set the phone on something steady and press the shutter. The shot takes the duration on the moon chip, which the app picks from the light unless one is set.
>
> The Lock Screen widgets and controls open the app after Face ID. There is no locked camera extension.

## Price

My pick is CA$4.99, paid up front. A camera app with no server has no running cost to pass on, and people resent a subscription for an app that costs nothing to run. After Apple's 15% (the Small Business Program, which you have to apply for), each sale brings in about CA$4.24, so the developer fee, call it CA$140 a year, breaks even at 33 sales. Three sales to strangers says more than any number of friends saying they'd buy it.

Runner up: free, with one in-app purchase for the long exposures. It brings more people in and a lot more support email.
