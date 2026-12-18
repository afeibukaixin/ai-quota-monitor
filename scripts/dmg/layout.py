"""给只读安装盘设置 Finder 图标视图，无需在 CI 上启动 Finder。"""
import sys
from pathlib import Path

from ds_store import DSStore
from mac_alias import Alias

volume = Path(sys.argv[1]).resolve()
background = Alias.for_file(str(volume / ".background.tiff"))
# 安装盘挂载后由 Finder 通过卷名及文件 ID 查找背景，避免写入构建机的临时路径。
background.volume.posix_path = b"/Volumes/AI Quota Monitor"
background.target.folder_name = b"AI Quota Monitor"
with DSStore.open(str(volume / ".DS_Store"), "w+") as store:
    root = store["."]
    root["vSrn"] = ("long", 1)
    root["icvl"] = ("type", b"icnv")
    root["bwsp"] = {
        "WindowBounds": "{{200, 160}, {600, 360}}",
        "ShowToolbar": False,
        "ShowStatusBar": False,
        "ShowTabView": False,
        "ShowPathbar": False,
        "ContainerShowSidebar": False,
        "PreviewPaneVisibility": False,
    }
    root["icvp"] = {
        "viewOptionsVersion": 1,
        "arrangeBy": "none",
        "backgroundType": 2,
        "backgroundImageAlias": background.to_bytes(),
        "showIconPreview": False,
        "showItemInfo": False,
        "labelOnBottom": True,
        "iconSize": 104.0,
        "textSize": 14.0,
        "gridSpacing": 100.0,
        "gridOffsetX": 0.0,
        "gridOffsetY": 0.0,
        "scrollPositionX": 0.0,
        "scrollPositionY": 0.0,
    }
    store[sys.argv[2]]["Iloc"] = (147, 165)
    store["Applications"]["Iloc"] = (453, 165)
