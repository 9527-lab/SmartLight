from __future__ import annotations

import argparse
import json
import os
import sys
import time
from datetime import datetime, timedelta
from pathlib import Path
from typing import Any
from urllib import parse

import requests

try:
    from mijiaAPI import LoginError, mijiaAPI, mijiaDevice
except ImportError as exc:
    print(
        json.dumps(
            {
                "ok": False,
                "error": {
                    "code": "missing_dependency",
                    "message": "mijiaAPI is not installed in this Python environment.",
                    "detail": str(exc),
                },
            }
        ),
        file=sys.stderr,
    )
    raise SystemExit(2)


DEFAULT_DATA_DIR = Path.home() / "Library" / "Application Support" / "SmartLight"
DEFAULT_AUTH_PATH = Path(os.environ.get("SMARTLIGHT_AUTH_PATH", DEFAULT_DATA_DIR / "auth.json"))
DEFAULT_CONFIG_PATH = Path(os.environ.get("SMARTLIGHT_CONFIG_PATH", DEFAULT_DATA_DIR / "smartlight_config.json"))
DEFAULT_POLL_TIMEOUT_SECONDS = 3
DEFAULT_REFRESH_INTERVAL_SECONDS = 20 * 60
LOGIN_TIMEOUT_SECONDS = 120


class BridgeError(Exception):
    def __init__(self, code: str, message: str, detail: str | None = None):
        super().__init__(message)
        self.code = code
        self.message = message
        self.detail = detail


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)

    try:
        result = args.handler(args)
        emit(result)
        return 0 if result.get("ok", False) else 1
    except BridgeError as exc:
        emit_error(exc.code, exc.message, exc.detail)
        return 1
    except KeyboardInterrupt:
        emit_error("interrupted", "Interrupted.")
        return 130
    except Exception as exc:
        emit_error(type(exc).__name__, str(exc))
        return 1


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="smartlight-bridge",
        description="CLI bridge between SmartLight and mijiaAPI.",
    )
    parser.add_argument("--auth-path", default=str(DEFAULT_AUTH_PATH))
    parser.add_argument("--config-path", default=str(DEFAULT_CONFIG_PATH))

    subparsers = parser.add_subparsers(dest="command", required=True)

    status_parser = subparsers.add_parser("status", help="Show auth and selected device status.")
    status_parser.add_argument("--no-refresh", action="store_true", help="Do not call _refresh_token.")
    status_parser.set_defaults(handler=command_status)

    login_start_parser = subparsers.add_parser("login-start", help="Create a QR login session.")
    login_start_parser.set_defaults(handler=command_login_start)

    login_poll_parser = subparsers.add_parser("login-poll", help="Poll a pending QR login session.")
    login_poll_parser.add_argument("--timeout", type=int, default=DEFAULT_POLL_TIMEOUT_SECONDS)
    login_poll_parser.set_defaults(handler=command_login_poll)

    devices_parser = subparsers.add_parser("devices", help="List Mijia devices.")
    devices_parser.add_argument("--refresh", action="store_true", help="Refresh device cache from Mijia.")
    devices_parser.set_defaults(handler=command_devices)

    select_parser = subparsers.add_parser("select-device", help="Persist the selected monitor light.")
    select_parser.add_argument("--did", required=True)
    select_parser.set_defaults(handler=command_select_device)

    selected_parser = subparsers.add_parser("selected-device", help="Show the selected device.")
    selected_parser.set_defaults(handler=command_selected_device)

    on_parser = subparsers.add_parser("on", help="Turn on the selected light if it is off.")
    on_parser.set_defaults(handler=lambda args: command_light_power(args, desired_on=True))

    off_parser = subparsers.add_parser("off", help="Turn off the selected light if it is on.")
    off_parser.set_defaults(handler=lambda args: command_light_power(args, desired_on=False))

    refresh_parser = subparsers.add_parser("refresh-loop", help="Refresh token periodically.")
    refresh_parser.add_argument("--interval", type=int, default=DEFAULT_REFRESH_INTERVAL_SECONDS)
    refresh_parser.set_defaults(handler=command_refresh_loop)

    return parser


def command_status(args: argparse.Namespace) -> dict[str, Any]:
    auth_path = resolve_path(args.auth_path)
    config_path = resolve_path(args.config_path)
    token = token_status(auth_path, refresh=not args.no_refresh)
    config = read_json(config_path, default={})

    return ok(
        "status",
        token=token,
        selected_device=config.get("selected_device"),
        pending_login=pending_login_path(auth_path).exists(),
        paths=paths_payload(auth_path, config_path),
    )


def command_login_start(args: argparse.Namespace) -> dict[str, Any]:
    auth_path = resolve_path(args.auth_path)
    config_path = resolve_path(args.config_path)
    api = mijiaAPI(str(auth_path))
    login = AsyncQRLogin(api, pending_login_path(auth_path))
    login_result = login.start()

    return ok(
        "login_start",
        login=login_result,
        token=token_status(auth_path, refresh=False),
        paths=paths_payload(auth_path, config_path),
    )


def command_login_poll(args: argparse.Namespace) -> dict[str, Any]:
    auth_path = resolve_path(args.auth_path)
    config_path = resolve_path(args.config_path)
    api = mijiaAPI(str(auth_path))
    login = AsyncQRLogin(api, pending_login_path(auth_path))
    login_result = login.poll(timeout_seconds=args.timeout)

    return ok(
        "login_poll",
        login=login_result,
        token=token_status(auth_path, refresh=False),
        paths=paths_payload(auth_path, config_path),
    )


def command_devices(args: argparse.Namespace) -> dict[str, Any]:
    auth_path = resolve_path(args.auth_path)
    config_path = resolve_path(args.config_path)
    config = read_json(config_path, default={})
    cached_devices = config.get("devices_cache", {}).get("devices", [])
    if cached_devices and not args.refresh:
        return ok(
            "devices",
            devices=cached_devices,
            count=len(cached_devices),
            cached=True,
            paths=paths_payload(auth_path, config_path),
        )

    api = require_valid_api(auth_path)
    devices = [simplify_device(device) for device in api.get_devices_list()]
    config["devices_cache"] = {
        "devices": devices,
        "refreshed_at": int(time.time()),
    }
    write_json(config_path, config)
    return ok(
        "devices",
        devices=devices,
        count=len(devices),
        cached=False,
        paths=paths_payload(auth_path, config_path),
    )


def command_select_device(args: argparse.Namespace) -> dict[str, Any]:
    auth_path = resolve_path(args.auth_path)
    config_path = resolve_path(args.config_path)
    api = require_valid_api(auth_path)
    devices = [simplify_device(device) for device in api.get_devices_list()]
    selected = next((device for device in devices if str(device["did"]) == str(args.did)), None)

    if selected is None:
        raise BridgeError("device_not_found", f"No device found for did={args.did}.")

    config = read_json(config_path, default={})
    config["selected_device"] = selected
    write_json(config_path, config)

    return ok("select_device", selected_device=selected, paths=paths_payload(auth_path, config_path))


def command_selected_device(args: argparse.Namespace) -> dict[str, Any]:
    config_path = resolve_path(args.config_path)
    config = read_json(config_path, default={})
    return ok("selected_device", selected_device=config.get("selected_device"))


def command_light_power(args: argparse.Namespace, desired_on: bool) -> dict[str, Any]:
    auth_path = resolve_path(args.auth_path)
    config_path = resolve_path(args.config_path)
    api = require_valid_api(auth_path)
    selected = selected_device_or_raise(config_path)
    device = mijiaDevice(api, did=str(selected["did"]))

    current_on = bool(device.on)
    toggled = current_on != desired_on
    if toggled:
        device.run_action("toggle")

    return ok(
        "set_power",
        selected_device=selected,
        previous_on=current_on,
        desired_on=desired_on,
        toggled=toggled,
    )


def command_refresh_loop(args: argparse.Namespace) -> dict[str, Any]:
    auth_path = resolve_path(args.auth_path)
    interval = max(60, int(args.interval))

    while True:
        result = ok(
            "refresh_tick",
            token=token_status(auth_path, refresh=True),
            next_refresh_after_seconds=interval,
        )
        emit(result)
        time.sleep(interval)


class AsyncQRLogin:
    def __init__(self, api: mijiaAPI, state_path: Path):
        self.api = api
        self.state_path = state_path

    def start(self) -> dict[str, Any]:
        location_data = self.api._get_location()
        if location_data.get("code", -1) == 0 and location_data.get("message", "") == "刷新Token成功":
            self.api._save_auth_data()
            self.api._init_session()
            remove_file(self.state_path)
            return {"state": "authenticated", "needs_scan": False}

        location_data.update(
            {
                "theme": "",
                "bizDeviceType": "",
                "_hasLogo": "false",
                "_qrsize": "240",
                "_dc": str(int(time.time() * 1000)),
            }
        )
        url = self.api.login_url + "?" + parse.urlencode(location_data)
        headers = {
            "User-Agent": self.api.user_agent,
            "Accept-Encoding": "gzip",
            "Content-Type": "application/x-www-form-urlencoded",
            "Connection": "keep-alive",
        }
        login_ret = requests.get(url, headers=headers, timeout=20)
        login_data = self.api._handle_ret(login_ret)

        state = {
            "lp": login_data["lp"],
            "qr": login_data.get("qr"),
            "login_url": login_data["loginUrl"],
            "headers": headers,
            "auth_seed": {
                key: self.api.auth_data[key]
                for key in ["ua", "deviceId", "pass_o"]
                if key in self.api.auth_data
            },
            "created_at": int(time.time()),
            "expires_at": int(time.time()) + LOGIN_TIMEOUT_SECONDS,
        }
        write_json(self.state_path, state)

        return {
            "state": "scan_required",
            "needs_scan": True,
            "qr": state["qr"],
            "login_url": state["login_url"],
            "expires_at": state["expires_at"],
        }

    def poll(self, timeout_seconds: int = DEFAULT_POLL_TIMEOUT_SECONDS) -> dict[str, Any]:
        state = read_json(self.state_path, default=None)
        if not state:
            raise BridgeError("no_pending_login", "No pending QR login session. Run login-start first.")

        if int(time.time()) > int(state.get("expires_at", 0)):
            remove_file(self.state_path)
            raise BridgeError("login_expired", "QR login session expired. Run login-start again.")

        session = requests.Session()
        try:
            lp_ret = session.get(state["lp"], headers=state["headers"], timeout=max(1, timeout_seconds))
        except requests.exceptions.Timeout:
            return {
                "state": "pending",
                "authenticated": False,
                "expires_at": state.get("expires_at"),
            }

        if self._is_expired_response(lp_ret):
            remove_file(self.state_path)
            raise BridgeError("login_expired", "QR code expired. Click Login to refresh the QR code.")

        try:
            lp_data = self.api._handle_ret(lp_ret)
        except LoginError as exc:
            if "DOCTYPE" in str(exc) or "code: 403" in str(exc):
                remove_file(self.state_path)
                raise BridgeError("login_expired", "QR code expired. Click Login to refresh the QR code.")
            raise

        self.api.auth_data.update(state.get("auth_seed", {}))
        for key in ["psecurity", "nonce", "ssecurity", "passToken", "userId", "cUserId"]:
            self.api.auth_data[key] = lp_data[key]

        session.get(lp_data["location"], headers=state["headers"], timeout=20)
        self.api.auth_data.update(session.cookies.get_dict())
        self.api.auth_data.update(
            {
                "expireTime": int((datetime.now() + timedelta(days=30)).timestamp() * 1000),
            }
        )
        self.api._save_auth_data()
        self.api._init_session()
        remove_file(self.state_path)

        return {"state": "authenticated", "authenticated": True}

    @staticmethod
    def _is_expired_response(response: requests.Response) -> bool:
        text = response.text.lstrip()
        return response.status_code == 403 or text.startswith("<!DOCTYPE") or text.startswith("<html")


def require_valid_api(auth_path: Path) -> mijiaAPI:
    if not auth_path.exists():
        raise BridgeError("auth_missing", f"auth.json not found at {auth_path}.")

    auth_data = read_json(auth_path, default={})
    if not has_required_auth_fields(auth_data):
        raise BridgeError(
            "auth_invalid",
            "Saved sign-in data is incomplete. Delete auth.json and login again."
        )

    api = mijiaAPI(str(auth_path))
    try:
        api._refresh_token()
    except LoginError as exc:
        raise BridgeError("auth_invalid", "Token is invalid. Please scan QR code to login again.", str(exc))
    return api


def token_status(auth_path: Path, refresh: bool) -> dict[str, Any]:
    payload: dict[str, Any] = {
        "auth_exists": auth_path.exists(),
        "valid": False,
        "state": "missing",
    }
    if not auth_path.exists():
        return payload

    try:
        auth_data = read_json(auth_path, default={})
        payload.update(auth_metadata(auth_data))
        payload["has_required_fields"] = has_required_auth_fields(auth_data)
        if refresh and not payload["has_required_fields"]:
            payload.update(
                {
                    "valid": False,
                    "state": "invalid",
                    "error": "Saved sign-in data is incomplete. Delete auth.json and login again.",
                }
            )
            return payload
        if not refresh:
            payload.update(
                {
                    "valid": bool(payload["has_required_fields"] and not is_auth_expired(auth_data)),
                    "state": "unchecked",
                }
            )
            return payload

        api = mijiaAPI(str(auth_path))
        api._refresh_token()
        auth_data = read_json(auth_path, default={})
        payload.update(auth_metadata(auth_data))
        payload["has_required_fields"] = has_required_auth_fields(auth_data)
        is_available = bool(api.available)
        payload.update({"valid": is_available, "state": "valid" if is_available else "invalid"})
    except Exception as exc:
        payload.update({"valid": False, "state": "invalid", "error": str(exc)})

    return payload


def auth_metadata(auth_data: dict[str, Any]) -> dict[str, Any]:
    expire_time_ms = auth_data.get("expireTime")
    save_time_ms = auth_data.get("saveTime")
    return {
        "user_id": auth_data.get("userId"),
        "expire_time_ms": expire_time_ms,
        "expires_at": timestamp_ms_to_iso(expire_time_ms),
        "save_time_ms": save_time_ms,
        "saved_at": timestamp_ms_to_iso(save_time_ms),
    }


def has_required_auth_fields(auth_data: dict[str, Any]) -> bool:
    required = ["ua", "ssecurity", "userId", "cUserId", "serviceToken"]
    return all(auth_data.get(key) for key in required)


def is_auth_expired(auth_data: dict[str, Any]) -> bool:
    expire_time_ms = auth_data.get("expireTime")
    if expire_time_ms is None:
        return False
    try:
        return int(expire_time_ms) <= int(time.time() * 1000)
    except (TypeError, ValueError):
        return True


def simplify_device(device: dict[str, Any]) -> dict[str, Any]:
    return {
        "did": str(device.get("did", "")),
        "name": device.get("name"),
        "model": device.get("model"),
        "home_id": str(device.get("home_id", "")) if device.get("home_id") is not None else None,
        "room_id": str(device.get("room_id", "")) if device.get("room_id") is not None else None,
        "is_online": device.get("isOnline", device.get("is_online")),
    }


def selected_device_or_raise(config_path: Path) -> dict[str, Any]:
    config = read_json(config_path, default={})
    selected = config.get("selected_device")
    if not selected or not selected.get("did"):
        raise BridgeError("device_not_selected", "No screen light device selected.")
    return selected


def ok(command: str, **kwargs: Any) -> dict[str, Any]:
    return {"ok": True, "command": command, **kwargs}


def emit(payload: dict[str, Any]) -> None:
    print(json.dumps(payload, ensure_ascii=False, separators=(",", ":")), flush=True)


def emit_error(code: str, message: str, detail: str | None = None) -> None:
    error = {"ok": False, "error": {"code": code, "message": message}}
    if detail:
        error["error"]["detail"] = detail
    emit(error)


def read_json(path: Path, default: Any) -> Any:
    if not path.exists():
        return default
    try:
        with path.open("r", encoding="utf-8") as file:
            return json.load(file)
    except (json.JSONDecodeError, ValueError):
        return default


def write_json(path: Path, data: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8") as file:
        json.dump(data, file, ensure_ascii=False, indent=2)


def remove_file(path: Path) -> None:
    try:
        path.unlink()
    except FileNotFoundError:
        pass


def pending_login_path(auth_path: Path) -> Path:
    return auth_path.parent / "login_state.json"


def paths_payload(auth_path: Path, config_path: Path) -> dict[str, str]:
    return {
        "auth": str(auth_path),
        "config": str(config_path),
        "login_state": str(pending_login_path(auth_path)),
    }


def resolve_path(path: str) -> Path:
    return Path(path).expanduser().resolve()


def timestamp_ms_to_iso(value: Any) -> str | None:
    if value is None:
        return None
    try:
        return datetime.fromtimestamp(int(value) / 1000).isoformat()
    except (TypeError, ValueError, OSError):
        return None


if __name__ == "__main__":
    raise SystemExit(main())
