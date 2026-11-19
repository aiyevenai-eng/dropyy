# dropyy

macOS 菜单栏里的暂存架。把文件拖进去先放着，也可以打开「最近下载」看缩略图。界面参考 Dropover。

源码是今天这份完整文件：`dropyy.swift`（2026-11-19）。

## 在另一台 Mac 上继续做

1. 安装命令行工具：`xcode-select --install`
2. 克隆这个私有仓库：

```bash
git clone https://github.com/aiyevenai-eng/dropyy.git
cd dropyy
```

3. 用 Cursor 打开 `dropyy` 文件夹，直接改 `dropyy.swift`。
4. 编译并打开：

```bash
sh build.sh
open dropyy.app
```

需要 Apple Silicon 或 Intel 的 Mac、macOS 12 及以上。编译结果是本机临时签名，没有上架公证。
