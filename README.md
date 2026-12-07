# MacroTime

MacroTime is a nutrition tracking and meal-planning app. The installable release is currently available for iPhone through TestFlight. Reviewers can use the Canvas source ZIP to run a browser preview on a computer or build the iOS app in an iPhone simulator on a Mac.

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

1. Email [macrotime.team@gmail.com](mailto:macrotime.team@gmail.com?subject=MacroTime%20TestFlight%20Access) with the subject **MacroTime TestFlight Access**. Include your name and the email address associated with the Apple Account you use for the App Store on your iPhone.
2. Install [TestFlight](https://apps.apple.com/app/testflight/id899247664) from the App Store on your iPhone.
3. When you receive the invitation from TestFlight, open it on your iPhone and tap **View in TestFlight**. Accept the invitation and tap **Install** next to **MacroTime**.
4. Open MacroTime and sign in or create a MacroTime account to start the walkthrough.

The most recently verified build is internal-only. Reviewers outside the team need a build enabled for external testing before an invitation can be sent. The team can confirm availability when you email. You can use the browser preview below while arranging iPhone access. [Apple’s external testing requirements](https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers/)

## Optional GitHub access

The MacroTime GitHub repository is private. Request access before opening, cloning, or downloading it.

1. Email [macrotime.team@gmail.com](mailto:macrotime.team@gmail.com?subject=MacroTime%20GitHub%20Access) with the subject **MacroTime GitHub Access**. Include your GitHub username.
2. Accept the GitHub repository invitation while signed in to the account you provided.
3. Open the [MacroTime repository](https://github.com/macrotimeteam/macrotime_app) to confirm that you can see the source files.

Install the [Flutter SDK](https://docs.flutter.dev/install) to run the project. With Git installed, clone the repository and install its Flutter dependencies. If Git prompts you to authenticate, use the GitHub account that accepted the invitation.

```bash
git clone https://github.com/macrotimeteam/macrotime_app.git
cd macrotime_app
flutter pub get
```

You can also choose **Code → Download ZIP** on GitHub after you have access. Follow the ZIP instructions above from the folder containing `pubspec.yaml`.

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

For help with TestFlight, GitHub access, or running the project, contact [macrotime.team@gmail.com](mailto:macrotime.team@gmail.com).
