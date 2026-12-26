# Stay iPhone Mic

A small macOS menu bar app that keeps your iPhone connected as your Mac's microphone.

macOS connects to the iPhone microphone only while an app is using it. If you use push-to-talk dictation, the iPhone reconnects and chimes every time you press the button. Stay iPhone Mic keeps the connection open, so you hear the chime once and dictation is ready right away.

It helps when you:

- work with your MacBook closed and can't use the built-in microphone
- need to speak quietly, holding the iPhone close to your mouth
- dictate in short bursts all day

The installed app is called **iPhone Mic Connect**.

## Install

Open Terminal and run:

```bash
curl -fsSL https://raw.githubusercontent.com/wooooooooook/stay-iphone-mic/main/install-iphone-mic.sh | bash
```

The script builds the app on your Mac and puts it in `~/Applications`. No administrator password is needed. When macOS asks for microphone access, click **Allow**.

## Requirements

- macOS 13 Ventura or later
- iPhone XR or later with iOS 16 or later
- The same Apple Account on both devices
- Wi-Fi and Bluetooth turned on for both devices
- Continuity Camera turned on: on the iPhone, **Settings → General → AirPlay & Continuity**
- Apple's Command Line Tools (the installer asks for them if they are missing)

## What it does

| When | What happens |
|---|---|
| You open the app | The iPhone becomes the default input, and the connection stays open |
| The connection drops | The app tries to reconnect automatically |
| You quit the app | The iPhone is released, and your previous microphone is restored |

If your previous microphone is no longer available, the app switches to the built-in microphone, then to any other microphone it finds.

## Use

1. Open **iPhone Mic Connect** from Spotlight.
2. Click the microphone icon in the menu bar and check that it says **Connected**.
3. In your dictation app, choose the system default microphone.
4. When you're done, choose **Quit** from the menu.

While the app is on, it keeps the iPhone as the default input. To use another microphone, turn the app off first.

## Good to know

- **Don't tap Disconnect on the iPhone.** iOS then removes the iPhone from the Mac's microphone list, and you need to connect it with a USB cable once to bring it back. Quit the app on the Mac instead.
- **Use a USB cable for long sessions.** It is steadier than wireless and keeps the iPhone charged.
- **Turn off Personal Hotspot.** Wireless Continuity doesn't work while the iPhone is sharing its cellular connection.
- **Chimes can still happen** when the app reconnects, for example after the Mac sleeps.
- **With more than one iPhone,** the app uses the first one it finds.

## Privacy

The microphone stays open while the app is on, and macOS shows its microphone indicator. The app discards the audio immediately. It doesn't record, save, or send anything, and it has no network code.

## How it works

The app finds the iPhone through CoreAudio by its Continuity transport type, or by name if that is missing. It sets the iPhone as the default input and keeps an `AVCaptureSession` running on it. Every two seconds it checks that audio is still arriving and reconnects if it isn't.

It is written in Swift with only Apple's frameworks.

## Languages

The app and installer follow your system language: English, Korean, or Japanese. Other languages fall back to English.

## Uninstall

Quit the app, then run:

```bash
rm -rf ~/Applications/"iPhone Mic Connect.app"
defaults delete local.iphonemickeeper
tccutil reset Microphone local.iphonemickeeper
```

## License

MIT License

## Author

[![Contributors](https://contrib.rocks/image?repo=wooooooooook/stay-iphone-mic)](https://github.com/wooooooooook/stay-iphone-mic/graphs/contributors)

## Support

[![Buy Me A Coffee](https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png)](https://buymeacoffee.com/wooooooooook)
