"""Ensure each test module loads the correct service package as ``app``."""

from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def purge_app_modules() -> None:
    for name in list(sys.modules):
        if name == "app" or name.startswith("app."):
            del sys.modules[name]


def prefer_service(service: str) -> Path:
    purge_app_modules()
    service_root = ROOT / "services" / service
    # Keep only this service first on sys.path
    filtered = [p for p in sys.path if "services" not in p.replace("\\", "/")]
    sys.path[:] = [str(service_root), str(ROOT), *filtered]
    return service_root
