<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/zh-Hans/hero-dark.png">
  <img src="../images/zh-Hans/hero-light.png" alt="Tendedero。截下来，复制好，统统挂起来晾着。一张便签和两张截图装在玻璃相框里，挂在 macOS 菜单栏下方的一根细绳上。">
</picture>

<h3 align="center"><a href="https://tendedero.app/?lang=zh-Hans">在 tendedero.app 上直接用浏览器试用&nbsp;&rsaquo;</a></h3>

<p align="center">
  免费开源。适用于 macOS 14 及以上。
  <br>
  <a href="../../../../releases/latest">下载&nbsp;&rsaquo;</a>
  &nbsp;&nbsp;
  <a href="#从源码构建">从源码构建&nbsp;&rsaquo;</a>
  <br><br>
  <a href="../../README.md">English</a>&nbsp;·&nbsp;<a href="README.es.md">Español</a>&nbsp;·&nbsp;<a href="README.gl.md">Galego</a>&nbsp;·&nbsp;<a href="README.fr.md">Français</a>&nbsp;·&nbsp;<a href="README.pt-BR.md">Português (Brasil)</a>&nbsp;·&nbsp;<a href="README.it.md">Italiano</a>&nbsp;·&nbsp;<a href="README.ja.md">日本語</a>&nbsp;·&nbsp;<a href="README.ko.md">한국어</a>&nbsp;·&nbsp;简体中文&nbsp;·&nbsp;<a href="README.tr.md">Türkçe</a>&nbsp;·&nbsp;<a href="README.az.md">Azərbaycanca</a>&nbsp;·&nbsp;<a href="README.hi.md">हिन्दी</a>&nbsp;·&nbsp;<a href="README.vi.md">Tiếng Việt</a>&nbsp;·&nbsp;<a href="README.el.md">Ελληνικά</a>&nbsp;·&nbsp;<a href="README.ru.md">Русский</a>
  <br>
  <sub>本文译自英文 README。如有出入，以英文版为准。</sub>
</p>

<p align="center">
  <a href="https://trendshift.io/repositories/287033?utm_source=trendshift-badge&amp;utm_medium=badge&amp;utm_campaign=badge-trendshift-287033" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/287033/daily?language=Swift" alt="alejandrobujan%2Ftendedero | Trendshift" width="250" height="55"/></a>
  <a href="https://trendshift.io/repositories/287033?utm_source=trendshift-badge&amp;utm_medium=badge&amp;utm_campaign=badge-trendshift-287033" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/287033/weekly?language=Swift" alt="alejandrobujan%2Ftendedero | Trendshift" width="250" height="55"/></a>
</p>

<br>

## 看不见，却够得着

你每截一张图、每复制一样东西，它都会挂到屏幕顶上的一根绳上。
把指针停在菜单栏中间，绳子就滑下来；移开，它就收起。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/zh-Hans/demo-dark.gif">
  <img src="../images/zh-Hans/demo-light.gif" alt="指针停在上边缘，绳子带着一张便签和两张截图轻轻摇晃着滑下来，单击复制一张截图，指针离开后绳子收起。">
</picture>

<br>
<br>

## 每个动作都有手势

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/zh-Hans/bento-dark.png">
  <img src="../images/zh-Hans/bento-light.png" alt="单击复制。长按标记。拖拽分享。松手放下。复制任何文字。在绳上搜索。">
</picture>

<br>
<br>

| | |
|:--|:--|
| 单击 | 点纸签复制注释，点原卡片复制原内容。便签会连同原有样式复制文字。 |
| 长按 | 用「标记」打开。便签则打开来编辑。 |
| 双击 | 带注释的条目会用「快速查看」显示注释和原内容。其他条目用「预览」打开，链接则用浏览器打开。 |
| 用力点按 | 用「快速查看」看一眼。 |
| 拖进 App | 送一份副本过去。原图仍挂在绳上。 |
| 拖进文件夹 | 存在那儿。原图从绳上取下。 |
| 拖到废纸篓，或点叉 | 松手丢弃。 |
| 按住 Shift 点击 | 选择多张。菜单、<kbd>⌘</kbd>&thinsp;<kbd>C</kbd>、<kbd>⌫</kbd> 和拖拽都会作用于所选的全部。按 <kbd>Esc</kbd> 或普通点击即可清除选择。 |
| 指针在绳上时按 <kbd>⌘</kbd>&thinsp;<kbd>Z</kbd> | 撤销刚才的操作：丢弃、固定或存储到桌面，整组选择也一并撤销。 |
| 指针在照片上时按 <kbd>空格</kbd> | 快速查看。 |
| 指针在照片上时按 <kbd>⌫</kbd> | 像点角上的按钮一样放开它。 |
| 右键点按，选“共享” | 通过隔空投送、信息、邮件等发送。原图仍挂在绳上。 |
| 右键点按，选“固定” | 留住它：它挂在绳结左边，用深空灰夹子夹着，新截图不会把它挤掉。 |
| 指针停在带注释的条目上，单独轻按并松开 <kbd>⌘</kbd> | 在原内容预览和注释纸签之间翻面。 |
| 右键点按，选“拿在手上” | 从绳上取下，工作时一直放在眼前。拿在手上的便签，文字可以选中。 |
| 在“访达”中右键点按图片或文本文件，选“挂到 Tendedero” | 把它固定挂到绳上。 |
| 打开「悬停时放大」后，指针停在照片上 | 在屏幕中央看大图。 |
| 指针停在菜单栏中间 | 在那一块屏幕上放下绳子。在菜单栏的「放下晾衣绳」中选择位置和等待时间。 |
| 点击菜单栏任意处 | 把绳子收起来。 |
| <kbd>⌃</kbd>&thinsp;<kbd>⌥</kbd>&thinsp;<kbd>T</kbd> | 显示或隐藏绳子。可在菜单栏的「快捷键」中更改。 |
| <kbd>⌃</kbd>&thinsp;<kbd>⌥</kbd>&thinsp;<kbd>F</kbd> | 在晾衣绳上搜索。可在菜单栏的「快捷键」中更改。 |

右键点击条目，选择「加入注释…」。白色纸签会朝前，注释文字可以搜索。点击纸签复制注释，点击露出的原卡片复制原始内容。双击带注释的条目，或将指针放在它上面按空格，即可在「快速查看」中同时看到注释和原内容。

<br>

## 桌面，终于清爽了

把截图交给 Tendedero<sup>1</sup>，它们就完全跳过桌面。
没有浮动缩略图。不用等五秒。拍下的瞬间即挂上绳，只有你拖出去的才会留下。

屏幕录制也会挂上绳，上面带一个播放按钮。按住即可剪辑。

同样的快捷键。同样的肌肉记忆。只是少了乱。

<br>

## 复制的文字、链接和图片也一样

在菜单栏的「挂上复制的内容」中逐项打开，只要有一项开启，图标里的衬衫就会被填满。

复制的文字会挂成一张便签，就像装在同样玻璃相框里的一页「备忘录」：第一行是标题，
Markdown 按格式显示，代码保留原有的分行。网址会挂成链接，显示它的网站和路径。
按住 <kbd>⌃</kbd> 截图，或在「预览」中复制图片，它也会像其他内容一样挂上绳。

密码栏里的内容、密码管理器标为私密的内容，以及通过通用剪贴板从其他设备传来的内容，都不会被保留。

<br>

## 绳上的一切，一搜即得

按 <kbd>⌃</kbd>&thinsp;<kbd>⌥</kbd>&thinsp;<kbd>F</kbd> 然后输入。只有匹配的内容会留在绳上：
截图里的文字（挂上的那一刻就在你的 Mac 上识别），以及每张便签和每个链接里的文字。
按 <kbd>Return</kbd> 复制最新的匹配项。

<br>

## 隐私是设计前提

没有账号。不联网。无统计。
Tendedero 完全在你的 Mac 上运行，连识别截图中的文字也不例外，你挂上的任何东西都不会离开这台电脑。

<br>

## 技术规格

| | |
|:--|:--|
| **兼容性** | macOS 14 Sonoma 及以上，Apple 芯片与 Intel 均支持。已针对 macOS 27 设计。 |
| **体积** | 5.1 MB |
| **语言** | 英语、西班牙语、加利西亚语、法语、巴西葡萄牙语、意大利语、日语、韩语、简体中文、土耳其语、阿塞拜疆语、印地语、越南语、希腊语、俄语 |
| **技术栈** | Swift、AppKit 与 SwiftUI |
| **网络访问** | 无 |
| **价格** | 免费 |
| **许可** | 代码为 MIT。名称与图标不在授权范围内。 |

<br>

## 安装

从[最新发布](../../../../releases/latest)下载磁盘映像，打开后把 Tendedero 拖进「应用程序」。也可以用 Homebrew 安装：

```sh
brew install tendedero
```

Tendedero 已使用 Developer ID 签名并通过 Apple 公证，打开方式和其他 App 一样。

<br>

## 从源码构建

```sh
git clone git@github.com:alejandrobujan/tendedero.git
cd tendedero
scripts/build-app.sh
open build/Tendedero.app
```

需要 Swift 工具链，Xcode 可选。若使用 macOS 27 的命令行工具，脚本会回退到随其一同安装的 macOS 26 SDK，因为新版 SDK 需要只有 Xcode 才带的 SwiftUI 宏插件。本地构建采用 ad-hoc 签名，所以每次重新构建后 macOS 都会再次询问桌面访问权限。

<details>
<summary>应用内部</summary>
<br>

| 文件 | 作用 |
|:--|:--|
| `AppDelegate.swift` | 菜单栏、快捷键、放下与收起绳子 |
| `LinePanel.swift` | 屏幕顶部那条透明的窄条 |
| `LineView.swift` | 绳子本身，以及每张照片挂在哪里 |
| `PeggedView.swift` | 一张照片或便签：玻璃相框、夹子、摇摆与微风 |
| `GrabArea.swift` | 单击、长按、拖放 |
| `ScreenshotWatcher.swift` | 发现新的截图 |
| `Inbox.swift` | 接管截图设置，之后再把它们放回去 |
| `ClipboardWatcher.swift` | 发现复制到剪贴板的图片、文字和链接 |
| `NoteSheet.swift` | 把复制的文字画成一页「备忘录」 |
| `Markdown.swift` | 便签里的 Markdown |
| `Markup.swift` | 打开系统「标记」编辑器并保存结果 |
| `Trim.swift` | 剪辑屏幕录制并保存结果 |
| `FullScreen.swift` | 判断何时该保持隐藏 |
| `Line.swift` | 绳上挂着什么，以及你能对它做什么 |
| `Held.swift` | 离开绳子、拿在你眼前的照片 |
| `SearchIndex.swift` | 在这台 Mac 上识别截图中的文字，供搜索使用 |
| `SearchBar.swift` | 绳子下方的搜索栏 |
| `Zoom.swift` | 悬停时照片的放大版 |
| `Share.swift` | 照片菜单中的「共享」 |

这里出现的每一张图——包括图标——都是由代码绘制的：
`scripts/make-icon.swift` 与 `scripts/make-readme-art.swift`。
`scripts/make-dmg.sh` 负责构建发布用的磁盘映像。

翻译文件位于 `Sources/Tendedero/Resources`，每种语言一个 `.lproj` 文件夹。
`swift scripts/check-strings.swift` 会检查是否有遗漏。

</details>

<br>

---

<sub>
1. 首次启动时，Tendedero 会询问是否接管你的截图。如果同意，它会关闭浮动缩略图，并把新截图保存到「图片 › Tendedero」，或你在菜单栏「截图位置」中选取的文件夹，这两项设置也可以在 Cmd+Shift+5 的「选项」中找到。你原来的设置会被保存，并在退出 Tendedero 或从菜单栏关闭该选项时恢复。当有 App 处于全屏时，Tendedero 会自动隐藏。
</sub>

<br>
<br>

<p align="center">
  <img src="../images/icon.png" width="64" height="64" alt="">
  <br>
  <sub>代码采用 MIT 许可。Tendedero 这一名称与图标不在许可范围内，因此 fork 需要自备名称与图标。详见 <a href="../../LICENSE">LICENSE</a>。</sub>
  <br>
  <sub>由 <a href="https://alejandrobujan.com">Alejandro Buján</a> 设计与开发。</sub>
</p>
