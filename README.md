# Forma Depth for iPhone

Install this native companion on your iPhone 16 with a Mac, Xcode and a free Apple Account. There are no third-party app purchases or Swift packages. Use a Mac you trust. Keep access to a Mac for reinstalling the app when the free seven-day signing profile expires.

## Download an unsigned test build

[Open the iPhone build workflow](https://github.com/Aaron-p-saji/FaRe_IOS/actions/workflows/ios.yml). Select a successful run, download the **FormaDepth-unsigned** artifact while signed in to GitHub, and extract the ZIP. Each build contains an arm64 iPhone IPA and a SHA-256 checksum. The build number follows the workflow run number. Artifacts are retained for 14 days.

On Windows, compare `Get-FileHash .\FormaDepth.ipa -Algorithm SHA256` with `FormaDepth.ipa.sha256`. Use a local signing tool such as [Sideloadly](https://sideloadly.io/) to sign your own build and install it on your connected iPhone. Keep Apple credentials out of GitHub. The free profile needs renewal after seven days. You can also build with Xcode using the instructions below.

Pushes and manual runs build and check the package. Pushing a version tag such as `v1.0.0` also publishes the IPA and checksum to GitHub Releases. The workflow checks the archive, executable, device platform, permissions and version. Test the TrueDepth camera and Wi-Fi connection on a real iPhone.

## Build directly on a Mac

1. Clone this repository or unzip the project on the Mac. Open **FormaDepth.xcodeproj** in an Xcode version that supports the phone's iOS version.
2. In Xcode → Settings → Accounts (Apple Accounts), sign in with your own Apple Account. You can use your free Personal Team.
3. Click the blue project icon, select the **FormaDepth** target and open **Signing & Capabilities**. Leave automatic signing on. Select your Personal Team. Replace `local.forma.depth.personal` with a unique bundle ID such as `com.yourname.formadepth123`. Keep that ID for renewals.
4. Connect the unlocked iPhone by USB. Trust the Mac, select your iPhone as the run destination, and enable Developer Mode under Settings → Privacy & Security when prompted. Restart and confirm on the phone. If prompted to trust your own developer profile, follow the device instructions.
5. Press ⌘R. Accept camera access. A simulator cannot validate the sensor. After installation unplug the phone and open **Forma Depth** from its home screen. If you are borrowing a Mac, sign out of Xcode after use.

## Use with the Windows studio

The iOS project builds independently of the Windows repository. To regenerate the Windows download, place the two repositories in sibling folders named `face_reconstruction` and `face_reconstruction_ios`. In the Windows repository, run `npm run package:ios`. For another location set `FORMA_IOS_DIR` to the root of this repository first.

## Stream to Windows

1. Put both devices on the same private network. Open http://localhost:3000/#truedepth on the Windows PC and select **Forma · Free** → **Pair iPhone**. If there are multiple adapters, select the Wi-Fi or Ethernet address on the same subnet as the phone. Use a private IPv4 address in the 10.x, 192.168.x or 172.16–31.x ranges.
2. In **Forma Depth**, tap **Scan desktop QR**. Use the rear camera to scan only your own PC screen. Allow local network access. Each code is single-use and expires after two minutes. The app switches to the front TrueDepth camera. Keep it upright, center the face and start around 40 cm away. The view is unmirrored. Use **Rotate 180°** if upside down.
3. Select **Freeze view** on the PC, drag to inspect, and choose **Save textured OBJ + depth**. Keep the extracted OBJ, MTL and JPG together for Blender. Resume or disconnect when finished. Stop the app on the phone.
4. If pairing fails, check that both devices can reach one another, local network access is allowed and Windows permits Forma on the trusted private network on TCP 3443. Guest Wi-Fi often isolates clients. Do not open a public port or install a root certificate. Disconnect and pair again if the address or certificate changes.

## Without Wi-Fi

Tap **Save on iPhone** → **Hold frame** → **Save file**. Save the .formadepth file in Files and transfer it privately to Windows, for example using a USB-C flash drive. Select **Open depth file** on the TrueDepth page and export the ZIP. USB charging cables alone do not expose the iPhone Files app as a flash drive.

## Limits and privacy

This is a single-view metric surface. The app requests unfiltered synchronized color and TrueDepth frames. Both the saved file and ZIP include the full image and depth map, including the background. No Face ID enrollment data is accessed. The live stream goes to the paired PC using TLS with the server certificate fingerprint in the QR. Stop and backgrounding end the connection. Keep captures private.

Check left/right alignment with an asymmetric object and compare the center distance and a known width against a ruler before relying on scale. Projection uses scaled camera intrinsics without lens distortion correction. A single capture does not reconstruct the back of the head.

For a compile check on the Mac, from the project root run `xcodebuild -project FormaDepth.xcodeproj -scheme FormaDepth -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build`. This does not install on the phone.

Apple documents [Personal Team limits](https://developer.apple.com/help/account/basics/about-your-developer-account/), [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) and [TrueDepth capture](https://developer.apple.com/documentation/avfoundation/streaming-depth-data-from-the-truedepth-camera).
