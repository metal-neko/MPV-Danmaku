# mpv Danmaku

为 mpv 加载 ASS 或 Bilibili XML 弹幕，支持文件选择、独立延迟调整、自动加载和 uosc 菜单。

## 安装

把以下内容复制到 mpv 配置目录：

```text
scripts/danmaku.lua
script-opts/danmaku.conf
```

Windows 默认配置目录通常是 `%APPDATA%\mpv`。便携版使用 mpv 程序旁的
`portable_config`。

将 `input.conf.example` 中需要的按键添加到自己的 `input.conf`。默认示例按 `D`
打开弹幕菜单。

## 功能

- 加载 `.ass` 和 Bilibili 格式 `.xml`
- XML 弹幕支持滚动、逆向、顶部、底部、字号和颜色
- 字号按视频分辨率等比例变化，并可从 uosc 选择大小档位
- 可从 uosc 选择常见中文字体；ASS 保留布局并应用所选字体和字号倍率
- 滚动弹幕使用固定像素速度，长短文字速度一致，可从 uosc 调整
- 默认使用完全不透明文字并关闭字体 hinting，减少移动时的发灰和模糊
- 延迟可按档位调整，也可手动输入任意正负秒数
- 延迟不修改 mpv 全局 `sub-delay`
- uosc 菜单显示当前文件、延迟、显示状态
- 从视频目录、`弹幕` 子目录和 `danmaku` 子目录选择文件
- Windows、macOS、Linux 系统文件选择框
- 自动加载与视频同名的 `.xml` 或 `.ass`

## 脚本消息

```text
script-binding danmaku/menu
script-binding danmaku/browse
script-binding danmaku/delay-forward
script-binding danmaku/delay-backward
script-binding danmaku/toggle
script-binding danmaku/unload
```

也可以直接发送：

```text
script-message-to danmaku load "D:\path\comments.xml"
script-message-to danmaku delay-add 0.5
script-message-to danmaku delay-set 0
```

## 说明

插件把弹幕作为主 ASS 字幕轨加载，以完整保留移动和定位标签。加载弹幕时，mpv
当前选中的普通字幕轨会被弹幕轨替换；卸载弹幕后可以从 uosc 字幕菜单重新选择普通
字幕。

uosc 菜单接口依据官方 `open-menu` / `update-menu` API 实现。未安装 uosc 时，
文件选择、延迟和显示开关仍可通过快捷键使用。
