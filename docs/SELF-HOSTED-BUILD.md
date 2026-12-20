# 自建中继定制版构建指南

本文面向 `springremember/dsh-Go` 这个 fork：在 **官方 1.7.0 源码** 基础上，把默认远程中继改成自建服务器（纯 IP + 自定义端口 + 私有 CA），并关闭应用内自动更新。

上游源码、运行时与许可仍归原作者；本仓库只保留部署侧的改动。

---

## 1. 这个版本和官方包的区别

| 项 | 官方包 | 本定制包 |
|---|---|---|
| 默认中继 | 官方域名 | 自建中继（`https://<IP>:<端口>`，编译时注入） |
| TLS 信任 | 公共 CA | 额外信任自建中继的私有 CA，并对该地址做叶子证书 SHA-256 pin |
| 自动更新 | 检查 GitHub Release / 官方清单 | **关闭**（`UpdateChecker.check()` 直接返回“无新版本”） |
| 签名 | 官方密钥 | `dsh-go-fixed.jks`（必须与已安装的 App 一致，否则无法覆盖安装） |
| 运行时 | 官方内置 rootfs | 本机用 `runtime/build-runtime.sh` 重新构建后打进 APK |

关键点：**中继地址、端口、证书 pin 不写进仓库**。它们只存在于构建机上的 `app/lib/net/relay_config.dart`（已 gitignore），仓库里只有占位模板 `relay_config.example.dart`。

---

## 2. 构建机要求

- Windows 10/11（本文以 Windows 为例；Linux/macOS 同理）
- Flutter **3.47.7**（Dart 3.13.5），`sdk: ^3.13.4` 要求
- JDK **17**（AGP 9.1 / Gradle 9.3.1 可用）
- Android SDK：platform 36、build-tools 36.0.0、platform-tools（Flutter 会自动补 NDK 28.2.13676358、platform 35/34、CMake）
- 内存 ≥ 16 GB（Gradle 堆 6 GB）
- 构建 runtime 需要 **WSL2 + Debian/Ubuntu**（`runtime/build-runtime.sh` 是 Linux 脚本，要用 `xz`、`ar`、`dpkg` 解包和 `npm ci`）

国内网络建议：

```powershell
$env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn'
$env:PUB_HOSTED_URL = 'https://pub.flutter-io.cn'
```

---

## 3. 构建材料

| 材料 | 用途 |
|---|---|
| 源码 zip / git 仓库 | 本仓库 main |
| `dsh-go-fixed.jks` | 发布签名密钥（与手机已装版本同一把） |
| `key.properties` | `storeFile=dsh-go-fixed.jks`、`storePassword`、`keyAlias`、`keyPassword` |
| `dsh_relay_ca.crt` | 自建中继的私有 CA（公钥，可直接放 `app/assets/`） |
| `libsqlite3.arm64.android.so` | sqlite3 的 arm64 预编译产物，避免构建时去 GitHub 下载 |
| `id_ed25519` | 可选的 GitHub 推送密钥 |

这些文件不要提交到仓库（keystore 与 `key.properties` 已在 `.gitignore` 中）。

---

## 4. 从零构建

### 4.1 取源码

```bash
git clone git@github.com:springremember/dsh-Go.git
cd dsh-Go
```

### 4.2 写入私有部署配置（不入库）

```bash
cp app/lib/net/relay_config.example.dart app/lib/net/relay_config.dart
```

然后填写真实值：

```dart
const relayServerUrl = 'https://<中继IP>:<端口>';
const relayHost = '<中继IP>';
const relayPort = <端口>;
const relayLeafSha256 = '<叶子证书 SHA-256>';
```

取叶子证书 pin（Linux/WSL 或 Git Bash 的 openssl）：

```bash
openssl s_client -connect <IP>:<端口> -servername <IP> </dev/null 2>/dev/null \
  | openssl x509 -noout -fingerprint -sha256
```

输出形如 `SHA256 Fingerprint=AB:CD:...`，去掉冒号、转小写即 `relayLeafSha256`。

CA 放到 `app/assets/dsh_relay_ca.crt`（`pubspec.yaml` 已声明该 asset）。

### 4.3 签名文件

```bash
cp dsh-go-fixed.jks          app/android/
cp key.properties            app/android/
cp dsh-go-fixed.jks          app/android/app/   # file() 按 app 模块目录解析，放两份最稳
```

校验指纹：

```bash
keytool -list -v -keystore app/android/dsh-go-fixed.jks -storepass <密码>
```

必须是手机已装 App 的同一张证书，否则 `INSTALL_FAILED_UPDATE_INCOMPATIBLE`。

### 4.4 构建 runtime（WSL2）

```bash
cd /path/to/dsh-Go
bash runtime/build-runtime.sh arm64-v8a
```

产物：`runtime/out/arm64-v8a/`（`assets/runtime/rootfs-arm64-v8a.tar.xz`、`manifest.json`、`jniLibs/arm64-v8a/lib{proot,proot-loader,talloc,android-shmem}.so`），大约 150 MB。

国内网络要点：

- `runtime/build-runtime.sh` 默认用清华镜像，若返回 403，把 `UBUNTU_MIRROR` / `UBUNTU_ARCHIVE_AMD64` / `UBUNTU_ARCHIVE_ARM64` 换成 `https://mirrors.aliyun.com/...`；
- `runtime/locks/ubuntu-noble-*.json` 里钉的包版本可能已从镜像池下架，用 `UPDATE_DEB_LOCK=1` 让脚本按当前镜像重新解析（哈希会一起更新）；
- Termux 仓库的 proot 版本会更新，`PROOT_VERSION` 与 `PIN[...]` 要按 `packages.termux.dev` 的 `Packages.gz` 同步；
- 依赖：`curl file binutils gpgv zstd xz-utils python3 patch git unzip`。

构建完把 `runtime/out` 放回 Windows 侧仓库的 `runtime/out`（该目录被 gitignore，不进仓库）。

### 4.5 sqlite3 的本地 `.so`

`sqlite3` 的 build hook 默认从 GitHub Release 下载 `libsqlite3.arm64.android.so`。网络不通时：

```powershell
New-Item -ItemType Directory -Force C:\tmp | Out-Null
Copy-Item libsqlite3.arm64.android.so C:\tmp\
```

然后修改 pub 缓存里实际解析到的版本（`pubspec.lock` 当前是 `3.9.2`）：

`%LOCALAPPDATA%\Pub\Cache\hosted\pub.flutter-io.cn\sqlite3-3.9.2\lib\src\hook\compile\description.dart`

在 `final tmp = File('${downloadedFile.path}.tmp');` 之前插入：

```dart
final local = File(r'C:\tmp\libsqlite3.arm64.android.so');
if (local.existsSync()) {
  local.copySync(downloadedFile.path);
  return downloadedFile;
}
```

顺序必须是：`flutter pub get` → 改缓存 → `flutter build`。

### 4.6 构建 APK

```powershell
cd app
flutter pub get
flutter build apk --release --flavor arm64 --target-platform android-arm64
```

产物：`app/build/app/outputs/flutter-apk/app-arm64-release.apk`。

Gradle 注意事项（`app/android/gradle.properties`）：

```properties
org.gradle.jvmargs=-Xmx6144m -XX:MaxMetaspaceSize=1024m -XX:ReservedCodeCacheSize=256m
kotlin.daemon.jvmargs=-Xmx2g
kotlin.incremental=false
disable-abi-filtering=true
```

- 文件必须是 **UTF-8 无 BOM**。PowerShell 5.1 的 `Set-Content -Encoding utf8` 会写 BOM，导致 `org.gradle.jvmargs` 整行失效、守护进程退回 512 MB 堆，表现为莫名其妙的 `OutOfMemoryError`。
- `kotlin.incremental=false` 用于规避 Windows 上 `Could not close incremental caches` 的 Kotlin 编译失败。

---

## 5. 产物校验

```powershell
aapt2 dump badging app-arm64-release.apk | Select-String "^package:"
keytool -printcert -jarfile app-arm64-release.apk
```

期望：

- `versionName='1.7.0'`，`versionCode` 为构建分钟（形如 `1206xxxx`），大于手机已装版本；
- 证书 SHA-256 与 `dsh-go-fixed.jks` 一致；
- 包内含 `assets/flutter_assets/assets/dsh_relay_ca.crt` 与 `assets/runtime/rootfs-arm64-v8a.tar.xz`；
- `lib/arm64-v8a/libapp.so` 里能检索到中继地址（该值来自本地 `relay_config.dart`）。

---

## 6. 安装与验证

1. 覆盖安装（versionCode 更高即可，无需卸载）。
2. 打开「远程」→「自建服务器」，地址应预填 `https://<IP>:<端口>`。
3. 登录。判断链路是否正常：
   - 中继服务器 nginx / access log 应出现来自手机的 `POST /api/v1/...` 与 `GET /ws/v1/connect`；
   - 若日志没有请求，说明客户端还没走到中继（地址被改、或回落到了其它默认值）。
4. 更新提示应不再出现（`UpdateChecker` 已默认关闭）。

---

## 7. 常见问题

| 现象 | 原因与处理 |
|---|---|
| `OutOfMemoryError`（lint / mergeResources） | 先看 `jcmd <pid> VM.flags` 里的 `MaxHeapSize`；若仍是 512 MB，检查 `gradle.properties` 是否有 BOM |
| `Could not close incremental caches` | `kotlin.incremental=false` + `flutter clean` |
| TLS 握手失败 / `HandshakeException` | CA 没被信任或证书 IP SAN 不匹配；确认 `relay_config.dart` 的 host 与证书 SAN 一致 |
| 登录提示“邮箱或密码不对”，但服务器无请求 | 客户端把请求发到了默认上游（`defaultRemoteServer` 回落）；确认 App 显式传入自建 origin |
| `INSTALL_FAILED_UPDATE_INCOMPATIBLE` | keystore 不是手机已装版本的那把 |
| `Keystore file not found` | `file()` 相对 app 模块目录解析，jks 需在 `app/android/app/` |
| sqlite3 hook 去 GitHub 下载失败 | 使用 `C:\tmp` 本地 `.so` 补丁（见 4.5） |
| `build-runtime.sh` 下载 404 / 403 | 换阿里云镜像 + `UPDATE_DEB_LOCK=1`，并同步 proot 版本与 pin |

---

## 8. 仓库纪律

- **不要**把中继 IP、端口、证书 pin、keystore、`key.properties` 提交进仓库；
- `app/lib/net/relay_config.dart` 与 `app/android/key.properties`、`app/android/**/*.jks` 已列入 `.gitignore`；
- CA 证书（`.crt`）是公钥材料，可以入库；
- 关闭自动更新是有意为之：官方 APK 不含本仓库的中继配置，装上会“更新丢配置”。需要恢复时用 `--dart-define=DSH_UPDATE_CHECKS=true` 构建。

---

## 9. 上游与许可

源码来自 [ccch1mneyyy/dsh-Go](https://github.com/ccch1mneyyy/dsh-Go)（AGPL-3.0，`sdk/`、`examples/` 为 MIT）。本 fork 仅包含部署配置、私有 CA 信任与更新开关的改动；再发布时请遵守上游的授权与署名要求。
