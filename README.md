# 墨读 · 本地 TXT 阅读器

自用的 Android / iOS 本地 TXT 小说阅读器。无广告、不联网、不需要账号，只做三件事：
把手机里的 TXT 导进来、正确解码、舒服地翻页读。

当前状态：**Android 可编译可安装**，核心算法和 UI 都有测试；iOS 工程已生成，等有 Mac 再编译。

---

## 已实现

| 能力 | 说明 |
|---|---|
| 导入 | 系统文件选择器（SAF）；也支持在别的 App 里「用其他应用打开 / 分享」直接进书架 |
| 编码识别 | UTF-8（含 BOM）、GBK/GB18030 双字节、UTF-16 LE/BE，自动嗅探 + 菜单里手动切换 |
| 章节解析 | 流式按字节扫描，支持 第X章/回/节/卷/集/篇/话、楔子/序章/番外/尾声、Chapter N |
| 目录过滤 | 书首的目录页不会变成重复章节；缩进的正文不会被误判成标题 |
| 分页 | 基于 TextPainter 真实行度量，翻页按像素位移，页与页之间断行完全一致 |
| 阅读 | 左右点击/滑动翻页、目录抽屉、章节滑杆、字号加减、三种主题、进度百分比 |
| 记忆 | 每本书的阅读位置、书架排序、主题与字号设置都持久化 |
| 书架 | 从文件名猜书名/作者、展示进度、长按删除 |
| 屏亮 | 阅读时保持屏幕常亮 |

## 还没做（按优先级）

1. **TTS 朗读** —— 系统语音离线朗读、后台播放、锁屏控制、章末自动续读
2. **全文搜索** —— 单本内搜索 + 书架全局搜索
3. **书签/笔记** —— 数据模型已留好位置（章节号 + 字符偏移）
4. **跨设备同步** —— 只同步几 KB 的进度 JSON；建议走 WebDAV 或局域网直连，不自己搭后端
5. **iOS 编译** —— 需要 macOS；Dart 代码本身是跨平台的，无需改动

---

## 三个关键设计

### 1. 永远不整本读进内存

TXT 动辄几十 MB。导入时用 256 KB 块流式扫描，**只解码可能是标题的短行**，其余字节只数换行，
产出每章的 (byteStart, byteEnd)。阅读时按章节字节区间随机读取再解码。

安全性依据：UTF-8 续字节是 0x80-0xBF，GBK 尾字节是 0x40-0xFE（不含 0x7F），
GB18030 四字节尾字节是 0x30-0x39——**都不可能等于 0x0A**，所以在字节层面数换行、
切章节是安全的，不需要先解码整个文件。

### 2. GBK 用编译进程序的映射表

Dart 原生只有 UTF-8。lib/core/gbk_table.g.dart 是生成出来的 GBK→Unicode 表
（126 x 190 = 23940 个码位，base64 打包约 64 KB），纯 Dart 查表解码：
离线、零平台依赖、可单元测试。生成脚本见 tool/generate_gbk_table.py。

GB18030 的四字节生僻字不在表里，会解码成替换字符；这类字在小说里极少，且检测器会给出提示。

### 3. 分页用「整块排版 + 位移」而不是重新排版

一次性把整章（超过 2 万字先切块）排好版，拿到每行的真实高度，再按视口高度切出页面。
渲染时那个文本框整体向上平移 page.top，用 ClipRect 裁出当前页。

好处：换行点、标点挤压、两端对齐在页边界两侧完全一致。如果改成「每页重新排版」，
页首第一行的断行位置会和上一页末尾对不上，读起来有明显跳跃感。

---

## 代码结构

```
lib/
  core/
    encoding.dart      编码嗅探 + UTF-8/GBK/UTF-16 解码
    gbk_table.g.dart   生成的 GBK 映射表（勿手改）
    chapter.dart       流式章节扫描器（按字节切行、只解码标题候选行）
    text_store.dart    单本文件的随机读取（RandomAccessFile）
    paginator.dart     分页引擎 + 长章节切块
    models.dart        Book / ReaderSettings / 主题
    library.dart       书架：导入、索引、进度、持久化（JSON）
  platform/native.dart MethodChannel：书籍目录、文件选择、常亮、外部打开
  ui/
    shelf_page.dart    书架
    reader_page.dart   阅读页
android/.../MainActivity.kt   SAF 选择 + 「用其他应用打开」接管
test/                 41 个测试：编码、章节、分页、文件名、真实样例文件、UI 冒烟
samples/              两本 GBK 示例书 + 一本 UTF-8（带目录页的那本专门测目录过滤）
tool/                 样例与 GBK 表的生成脚本
```

依赖只有 path（字符串拼路径），没有数据库、没有第三方 UI、没有网络库。

---

## 在这台机器上构建

工具链已经装好：

| 组件 | 位置 |
|---|---|
| Flutter 3.50.2 / Dart 3.14.2 | D:\flutter |
| JDK 17 (Temurin) | D:\sdk\jdk17\jdk-17.0.21.1+2 |
| Android SDK 36 + build-tools 36 | D:\sdk\android |
| 镜像 | FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn、PUB_HOSTED_URL=https://pub.flutter-io.cn |

新开一个终端（让用户级 PATH 生效）后：

```powershell
cd C:\Users\Administrator\Documents\deepseek-harness\default-workspace\moyu_reader
flutter test                 # 41 个测试
flutter build apk --release  # 产物 build\app\outputs\flutter-apk\app-release.apk
flutter run                  # 手机连 USB 并开启调试后直接装到机器上
```

装到手机：把 app-release.apk 传到手机点安装即可（允许「安装未知来源应用」）。
release 包目前用 debug 签名，自用够了；要发版再生成正式 keystore。

## 先看看长什么样

没装到手机上也可以先看截图。`preview/` 里的图片是**真实渲染**出来的（Flutter 测试引擎，
思源宋体、真实分页、真实主题），不是设计稿：

| 文件 | 内容 |
|---|---|
| `1-书架-空.png` | 空书架引导 |
| `2-书架-三本书.png` | 三本书，含编码与章节数 |
| `3-阅读页.png` | 米黄主题阅读页 |
| `4-阅读菜单.png` | 中间点按后的字号/主题/目录/编码面板 |
| `5-目录.png` | 章节抽屉，当前章高亮 |
| `6-夜间主题.png` | 夜间主题 |
| `7-编码切换.png` | 手动切换编码（GBK 已选中） |

重新生成（改了 UI 之后）：

```powershell
flutter test tool/preview/preview_test.dart   # 输出到 preview/*.png
```

脚本会自动加载 `C:\Windows\Fonts\NotoSerifSC-VF.ttf` 和 SDK 里的 MaterialIcons，
并重新打开阴影渲染，所以截图和真机观感基本一致（只在 Windows 上没有状态栏/刘海）。
## 真机上怎么试

1. 打开 App → 「选择 TXT 文件」→ 选一个下载好的小说
2. 或者在文件管理器 / 浏览器下载完成后点「用其他应用打开」→ 选「墨读」
3. 看三件事：**有没有乱码**（编码验证）、**目录对不对**（章节解析）、**翻页是否断行整齐**（分页）
4. 出现乱码时：点屏幕中间 → 「编码」→ 换 UTF-8 / GBK / UTF-16 再试

samples/ 里三本示例书可以先用来验机，其中「带目录」那本是故意做来测目录过滤的。

---

## 构建环境踩过的坑（已解决，记下来免得再踩）

| 现象 | 原因 | 处理 |
|---|---|---|
| Flutter 包下到一半停住 | 1.79 GB 长连接被中间设备掐断 | 换 storage.flutter-io.cn 镜像 + curl -C - 断点续传循环 |
| 构建无限挂起、CPU 空转 | 这台机器到 Maven Central 会「接受连接后静默」，Gradle 默认没有超时 | android/gradle.properties 里设 connectionTimeout=20000 / socketTimeout=30000 |
| 解析依赖特别慢 | 阿里云 public 聚合仓库缓存未命中时单次请求要 18 秒 | 只保留阿里云的 google 镜像，其余走 Maven Central |
| 首次构建多下了 2 GB NDK | AGP 9 为裁剪原生库符号会拉 NDK 28 | 只发生一次，之后走缓存 |

## 已知限制

- **目录与正文混排的极端文件**：如果书首目录页后面紧跟一句说明文字，最后一个目录条目会被当成正文，
  多出 1 个章节。用「目录」抽屉能看出来，暂未处理。
- **GB18030 四字节生僻字**：显示为替换字符（表里没有），小说里极少见；检测器会在书架上给提示。
- **超长单章**：一章超过 2 万字会自动切块排版，翻到块边界时可能有一页没排满。
- **iOS**：工程已生成但没编译过，需要 macOS。
- **release 签名**：当前用 Android debug 证书，自用没问题，不能上应用商店。