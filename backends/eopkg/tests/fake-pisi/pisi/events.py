from enum import Enum
from dataclasses import dataclass
@dataclass(frozen=True)
class EventInfo:
    name: str
    label: str
    done_label: str
class Operation(Enum):
    INSTALL = EventInfo("install", "Installing", "Installed")
    UPGRADE = EventInfo("upgrade", "Upgrading", "Upgraded")
    REMOVE = EventInfo("remove", "Removing", "Removed")
    DOWNLOAD = EventInfo("download", "Downloading", "Downloaded")
    CONFIGURE = EventInfo("configure", "Configuring", "Configured")
    REPOUPDATE = EventInfo("repoupdate", "Updating repositories", "Updated repositories")
