"""Tell Chromium whether to be dark or light, while it runs.

Usage: theme_portal.py <file that contains "dark" or "light">

Chromium asks the desktop's settings portal for this, and there is no desktop here. This program
takes the portal's name on the session bus and answers that one question; the file is watched.
"""

import asyncio
import sys
from pathlib import Path

from dbus_next import PropertyAccess, Variant
from dbus_next.aio import MessageBus
from dbus_next.errors import DBusError
from dbus_next.service import ServiceInterface, dbus_property, method, signal

NAMESPACE = "org.freedesktop.appearance"
KEY = "color-scheme"
# Values defined by the portal; 0 means "no preference".
SCHEMES = {"dark": 1, "light": 2}
POLL_SECONDS = 1


def read_scheme(path: Path) -> int:
    try:
        return SCHEMES.get(path.read_text().strip(), 0)
    except FileNotFoundError:
        return 0


class Settings(ServiceInterface):
    def __init__(self, scheme: int) -> None:
        super().__init__("org.freedesktop.portal.Settings")
        self.scheme = scheme

    def value(self, namespace: str, key: str) -> Variant:
        if (namespace, key) != (NAMESPACE, KEY):
            raise DBusError("org.freedesktop.portal.Error.NotFound", "Requested setting not found")
        return Variant("u", self.scheme)

    @method()
    def ReadAll(self, namespaces: "as") -> "a{sa{sv}}":
        return {NAMESPACE: {KEY: Variant("u", self.scheme)}}

    @method()
    def ReadOne(self, namespace: "s", key: "s") -> "v":
        return self.value(namespace, key)

    @method()
    def Read(self, namespace: "s", key: "s") -> "v":
        # The older call wraps the value twice.
        return Variant("v", self.value(namespace, key))

    @signal()
    def SettingChanged(self) -> "ssv":
        return [NAMESPACE, KEY, Variant("u", self.scheme)]

    @dbus_property(access=PropertyAccess.READ)
    def version(self) -> "u":
        return 2


async def main() -> None:
    path = Path(sys.argv[1])
    settings = Settings(read_scheme(path))
    bus = await MessageBus().connect()
    bus.export("/org/freedesktop/portal/desktop", settings)
    await bus.request_name("org.freedesktop.portal.Desktop")
    while bus.connected:
        await asyncio.sleep(POLL_SECONDS)
        scheme = read_scheme(path)
        if scheme != settings.scheme:
            settings.scheme = scheme
            settings.SettingChanged()


if __name__ == "__main__":
    asyncio.run(main())
