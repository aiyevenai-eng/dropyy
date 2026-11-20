# dropyy

macOS 菜单栏里的暂存架。把文件拖进去先放着，也可以打开「最近下载」看缩略图。界面参考 Dropover。

## 直接下载（Release）

到 [Releases](https://github.com/aiyevenai-eng/dropyy/releases) 下载最新的 `dropyy-macos.zip`：

1. 解压得到 `dropyy.app`
2. 右键 → 打开（本机临时签名，未做 Apple 公证）
3. 菜单栏会出现 dropyy；快捷键可显示 / 隐藏暂存架与最近下载

需要 Apple Silicon 或 Intel 的 Mac、macOS 12 及以上。

## 从源码编译

1. 安装命令行工具：`xcode-select --install`
2. 克隆仓库：

```bash
git clone https://github.com/aiyevenai-eng/dropyy.git
cd dropyy
```

3. 编译并打开：

```bash
sh build.sh
open dropyy.app
```

源码入口：`dropyy.swift`。
