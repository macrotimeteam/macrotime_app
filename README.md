# MacroTime

MacroTime is a nutrition tracking and meal-planning app. Reviewers can [install the iPhone beta through TestFlight](#install-on-an-iphone). The Canvas source ZIP and public GitHub repository also support a browser preview or an iPhone simulator on a Mac.

## Contributor credits

- **Arthur Lee** uses the [MacroTime Team GitHub account](https://github.com/macrotimeteam), which appears as `@macrotimeteam` in the GitHub contributor list.
- **Jiles Smith** ([`@jgithubj2022`](https://github.com/jgithubj2022)) built the [Dashboard integration for signed-in meals and nutrition goals](https://github.com/macrotimeteam/macrotime_app/pull/4).
- **Julian Wang** added food search, barcode lookup, Open Food Facts integration, and Profile settings for allergies, food preferences, and nutrition goals. [`@JulianjinUF`](https://github.com/JulianjinUF) · [Food Database and Profile changes](https://github.com/macrotimeteam/macrotime_app/pull/2)
- **Manraj** built Kitchen inventory and Grocery workflows, including ingredient matching, shortage calculations, and moving purchases into inventory. [`@ManrajC5`](https://github.com/ManrajC5) · [Kitchen and Grocery changes](https://github.com/macrotimeteam/macrotime_app/commit/77d713b81faeeb385195a8b3642c1b4185dd8941)
- **Mohammad Ali Khan** built the Meal Log, including meal entry and editing, and implemented daily and weekly nutrition calculations. [`@malikhan25`](https://github.com/malikhan25) · [Meal Log and Nutrition changes](https://github.com/macrotimeteam/macrotime_app/commit/4d21786b282176b4433c1127666b1abe07bfef76)

See the [GitHub contributors page](https://github.com/macrotimeteam/macrotime_app/graphs/contributors) for commit activity.

## Start with the Canvas source ZIP

1. Download `MacroTime-source.zip` from Canvas and extract it.
2. Install the [Flutter SDK](https://docs.flutter.dev/install) and Chrome. Make sure `flutter --version` works in a new terminal.
3. Open a terminal in the extracted `MacroTime` folder that contains `pubspec.yaml`.
4. Run these commands to install dependencies and open the browser preview.

   ```bash
   flutter pub get
   flutter run -d chrome
   ```

The source ZIP contains MacroTime release source revision `2283c82`. The browser preview requires internet access to download Flutter dependencies on first setup and can run without a GitHub account or TestFlight invitation. For an iPhone simulator on a Mac, follow the simulator section below after extracting the ZIP and running `flutter pub get`.

## Install on an iPhone

1. Install [TestFlight](https://apps.apple.com/app/testflight/id899247664) from the App Store on your iPhone.
2. On that iPhone, open the [MacroTime public TestFlight link](https://testflight.apple.com/join/H7qEsCy7) and tap **View in TestFlight**. Tap **Accept**, then tap **Install** next to **MacroTime**. You can join directly without requesting an email invitation.
3. Open MacroTime and sign in or create a MacroTime account to start the walkthrough.

The public link has five tester slots. If TestFlight reports that the beta is full or unavailable, you can [run the browser preview](#run-the-browser-preview) while iPhone access is being arranged.

### Email invitation as a last resort

If the public link is full or you still need help joining, email [macrotime.team@gmail.com](mailto:macrotime.team@gmail.com?subject=MacroTime%20TestFlight%20Access) with the subject **MacroTime TestFlight Access**. Include your name, the email address you use for TestFlight, and what the public link showed. The team can send an individual invitation when an external build is available. Open that invitation on your iPhone, tap **View in TestFlight**, then accept and install MacroTime.

## Get the source from GitHub

Anyone can browse, clone, or download the [public MacroTime repository](https://github.com/macrotimeteam/macrotime_app). To download a copy, choose **Code → Download ZIP** on GitHub, then extract it and open the folder containing `pubspec.yaml`.

To clone the repository, install Git and the [Flutter SDK](https://docs.flutter.dev/install), then run the following commands.

```bash
git clone https://github.com/macrotimeteam/macrotime_app.git
cd macrotime_app
flutter pub get
```

Open the folder containing `pubspec.yaml` in VS Code or use a terminal to follow the browser preview or simulator steps below.

## Run the browser preview

Install Chrome, then start the preview from the project folder on Windows or macOS.

```bash
flutter run -d chrome
```

Flutter opens a local preview in Chrome. You can explore the interface and try the locally available features, such as viewing the Dashboard, adding a meal, or browsing Kitchen. Preview data may reset when you reload the page. Use the iPhone build to review account sync, live AI Coach, and camera-based workflows.

To use another browser, start the local server with the command below and open [http://localhost:8080](http://localhost:8080) on the same computer.

```bash
flutter run -d web-server --web-port 8080
```

Keep the terminal open while using the preview. Press `Ctrl+C` to stop it.

## Run in an iPhone simulator on a Mac

1. Install full Xcode, an iOS simulator runtime, and CocoaPods. Follow the [Flutter iOS setup guide](https://docs.flutter.dev/platform-integration/ios/setup) to finish configuring Xcode.
2. Open the iPhone simulator from Xcode and boot an iPhone. Run the following commands from the MacroTime project folder.

   ```bash
   flutter doctor -v
   flutter devices
   flutter run -d "DEVICE_ID"
   ```

   Replace `DEVICE_ID` with the identifier shown for your running iPhone simulator.
3. Use the simulator to review the iOS layout and navigation. Sign-in and cloud features require access to the configured Firebase backend. Use a physical iPhone for barcode scanning, photo capture, and TestFlight verification.

For help running the project, contact [macrotime.team@gmail.com](mailto:macrotime.team@gmail.com).
