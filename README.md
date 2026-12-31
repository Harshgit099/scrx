# Screen Live

Streams your phone screen and mic, with a text and logo overlay, to YouTube, Twitch, Kick or your own
RTMP/RTMPS server, one at a time or several together.

**Status: first version, not yet compiled or tested on a phone.** Expect to fix some errors on the first build.
The script that adds the iPhone broadcast extension to Xcode has not been run either.

## Get the Android APK without installing anything

1. Create a free GitHub account and a new repository.
2. Upload everything in this folder, including the `.github` folder.
3. Open the **Actions** tab and wait for the **Build** run.
4. Open the run and download `screenlive-apk`, unzip it, and install the APK on your phone
   (allow "install unknown apps" when asked).

If the run fails, copy the red error lines and send them to whoever is helping you.

## Build on your computer

1. Install Flutter (https://docs.flutter.dev/get-started/install).
2. Run `ORG=com.yourname ./setup.sh`
3. `cd build_project && flutter run`

On Windows, run the script in Git Bash. If `python3` is not found there, install Python first.

## iPhone

You need a Mac with Xcode, and a real iPhone (screen broadcast does not work in the simulator).

1. `gem install xcodeproj`, then `ORG=com.yourname ./setup.sh`
2. Open `build_project/ios/Runner.xcworkspace` in Xcode.
3. For **both** targets (Runner and Broadcast): choose your Team under Signing & Capabilities,
   and check that the App Group `group.com.yourname.screenlive` is ticked.
4. Run on your phone. In the broadcast panel, turn the **Microphone on**, then Start Broadcast.

App Groups may require a paid Apple Developer account.

## Platforms

| Platform | Server URL | Where to get the stream key |
|---|---|---|
| YouTube | filled in | YouTube Studio, **Go live** |
| Twitch | filled in | Creator Dashboard, Settings, Stream |
| Kick | example filled in, **check yours** | Channel, Stream URL and Key |
| Custom | you enter it | your server |

Turn on one or more platforms. Each one uses its own upload bandwidth (about 3 Mbps at 720p).
Read each platform's rules before streaming to several at once. Test with YouTube set to Unlisted first.

## Test checklist

- Stream appears on each platform alone, then on all together, with sound from the mic.
- A wrong key on one platform does not stop the others.
- Overlay sits in the chosen corners, in portrait and landscape.
- Switching to another app keeps the stream running.
- Changing overlay text while live updates the stream.
- Mute, stop, and a short internet drop behave correctly.
- iPhone: rotate the phone and check the picture is the right way up. Stream for 15+ minutes.
  Several platforms at once uses more of the extension's limited memory, so test that carefully.

## Not included yet

Camera, phone/game audio, chat, platform login, recording.

The stream key is saved unencrypted on the phone. Change this before publishing the app.

## Where the code is

- `app/lib/` – app screen and overlay drawing (shared)
- `native/android/` – screen capture and streaming (RootEncoder 2.8.2)
- `native/ios/` – broadcast extension (HaishinKit 2.3.3)
