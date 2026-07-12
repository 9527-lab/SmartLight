# SmartLight Python Bridge

This bridge wraps `mijiaAPI` behind JSON CLI commands. The macOS app can call
these commands without importing Python code directly.

## Standalone binary (PyInstaller)

A self-contained binary can be built so no Python environment is needed at
runtime:

```sh
pip install pyinstaller
pyinstaller --onefile --name smartlight-bridge --distpath . smartlight_cli.py
rm -rf build *.spec
```

The binary will be at `smartlight-bridge` and accepts the same arguments:

```sh
./smartlight-bridge --auth-path ~/Library/Application\ Support/SmartLight/auth.json status
```

The macOS app prefers this binary when it exists, falling back to the Python
source otherwise.

## Python source (fallback)

Use the Python environment that already has `mijiaAPI` installed:

```sh
python smartlight_cli.py status
```

By default the bridge reads from the macOS app support directory:

```text
~/Library/Application Support/SmartLight/auth.json
~/Library/Application Support/SmartLight/smartlight_config.json
```

You can override those defaults with explicit CLI arguments:

```sh
python smartlight_cli.py \
  --auth-path /Users/hehaoyang/MiS1LightController/auth.json \
  --config-path /Users/hehaoyang/MiS1LightController/smartlight_config.json \
  status
```

## QR Login Flow

Start a QR session:

```sh
python LightBridge/smartlight_cli.py login-start
```

The output contains `login.qr` and `login.login_url`. Show either one in the
configuration UI, then poll until authenticated:

```sh
python LightBridge/smartlight_cli.py login-poll --timeout 3
```

## Device Setup

List devices:

```sh
python LightBridge/smartlight_cli.py devices
```

This uses the cached device list when one exists. To refresh from Mijia and
update the cache:

```sh
python LightBridge/smartlight_cli.py devices --refresh
```

Persist the monitor light:

```sh
python LightBridge/smartlight_cli.py select-device --did 874718355
```

## Power Commands

The commands read the current `device.on` value first. They only call
`run_action("toggle")` when a state change is needed.

```sh
python LightBridge/smartlight_cli.py on
python LightBridge/smartlight_cli.py off
```

## Refresh Loop

For a long-running helper process:

```sh
python LightBridge/smartlight_cli.py refresh-loop --interval 1200
```

Each tick prints one JSON line with the current token state.
