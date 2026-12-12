# re-biil

哔哩哔哩 9.4.0（90400100）iPhone 首页导航样式适配。首个测试包为 arm64，需自签安装。仅适用于指定的原包。

### 首页变化

- 将顶部搜索框的位置让给频道条。频道标题和选中项从原控件读取，直播、推荐、热门、动画、影视随原分页切换。点击转回原事件，窄屏可横向滚动。
- 将首页、关注、会员购、我的四个原按钮排在同一块玻璃上。若第二项显示“动态”，只将可见文字换成“关注”。保留原图标、角标和单击、双击处理。
- 右侧圆形按钮调用原有搜索控件。保留头像和消息，在有分类按钮时转发其动作。离开首页时撤下适配层。非首页页面沿用原布局。
- 优先使用 iOS 26 的 UIGlassEffect，早期系统使用系统模糊材质。保留原包全局界面兼容设置。遇到未知控件组合、非四项底栏、额外发布按钮、横屏、无搜索事件或辅助功能大字号时，可能回退原布局。

### 交付范围

[下载测试 IPA](https://github.com/LigHTimsss/re-biil/releases/tag/v0.1.0) · [SHA-256 校验文件](re-biil-9.4.0-unsigned.ipa.sha256)

代码只包含本次适配层、构建与验证脚本，不包含哔哩哔哩或 NewBi 的源码。原 IPA 已包含其他第三方插件，打包时原样保留。安装包未使用有效的设备签名。安装前需自行签名，包含新增的 Frameworks/ReBiil.dylib 和原有嵌套组件。旧签名数据仅供重签工具读取，不能凭此安装。

已在 Windows 上用 Clang 和 LLD 编译链接 arm64，检查 Mach-O、资源一致性和几何计算。尚未在 iPhone 上运行或验证真实的频道配置、搜索动作、原生玻璃效果、双击刷新和折叠过渡。请将本版本视为测试版。

### 本地构建

需要 Python 3.10+。在 Mac 上用已选定的 iOS SDK 和 Xcode 命令行工具运行以下命令。

```sh
python3 build.py
python3 package.py /path/to/original.ipa
python3 package.py /path/to/original.ipa --verify-only
cc test_geometry.c -o build/test_geometry -lm && build/test_geometry
```

在 Windows 使用支持 arm64 Apple 目标的 LLVM Clang、Mach-O LLD 和本地 iPhoneOS16.5.sdk。构建时使用的 Theos SDK 仓库修订号为 0222fd5413cf4b9af096f37b4621afa2688572f7。SDK 和工具链不随本仓库分发。

```powershell
python build.py --sdk C:/SDK/iPhoneOS16.5.sdk --clang clang.exe --lld ld.lld.exe
python package.py C:/path/to/original.ipa
python package.py C:/path/to/original.ipa --verify-only
```

原始 IPA 的 SHA-256 必须为 `d16298b81a0add2c92abe555a5814528fae2e1e239fde3cf9d80f68b1971da30`。脚本拒绝其他版本。它在原可执行文件已有的头部空白区追加一个可选依赖，并加入新库，输出到 `build/re-biil-9.4.0-unsigned.ipa`。每次都会重新读取输出，核对主程序头、头部之后的全部字节、每个原始资源、文件模式和新增库。重新编译时工具链版本、UUID 和压缩器可能改变输出哈希，发布校验文件只对应上传的成品。

### 真机检查

1. 在首页确认五频道与列表一起上移，头像、消息和分区仍可用。逐个点击、重选、横滑和中途取消，观察高亮及刷新。
2. 在列表中部打开右侧搜索，检查键盘与原搜索页。分别取消和侧滑返回，确认原频道与滚动位置。
3. 检查四个底栏入口、角标、首页双击、上下滚动折叠、深浅色、前后台、旋转和播放全屏。其他页面不应残留首页装饰。
4. 若退回原界面，请记录 iOS 版本、顶部与底部实际标签、折叠前后截图。需要撤销时请使用保留的原始 IPA。
