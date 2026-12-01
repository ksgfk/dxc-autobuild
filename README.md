# dxc-autobuild

DXC 自动构建与发布（GitHub Actions）。

## Workflows

- Windows x64: `.github/workflows/build_win_x64.yaml`
- macOS arm64: `.github/workflows/build_macos_arm64.yaml`
- Linux x64: `.github/workflows/build_linux_x64.yaml`（Ubuntu 24.04）

## 使用方式（手动触发）

在 GitHub 仓库页面进入 **Actions**，选择对应 workflow，点击 **Run workflow**，填写：

- `dxc_ref`：`ksgfk/DirectXShaderCompiler` fork 上可检出的提交、分支或 tag。Windows 和 macOS 默认使用 `b7f344b3f`，Linux 默认使用带 Linux SDK 支持的 `d951e0012`。
- `package_version`：写入包文件名的版本号（默认 `1.9.2609.radray.5`）。只允许字母、数字、`.`、`_`、`+` 和 `-`。

测试 Linux 构建时选择 **Build DXC Linux x64**，保留默认输入并点击 **Run workflow**。成功后可在该次运行的
**Artifacts → dxc-linux-x64** 下载 SDK ZIP 与 SHA256 manifest。勾选 `publish` 会在验收通过后将同一份产物上传到 `latest` Release。

## 产物与发布行为

- 构建脚本会生成带版本的平台 zip 包，例如 `dxc-windows-x64-1.9.2609.radray.5.zip` 和 `dxc-macos-arm64-1.9.2609.radray.5.zip`。
- Windows、macOS 和勾选了 `publish` 的 Linux 工作流使用滚动 Release `latest`（标题为 `DXC Autobuild (Latest)`）。发布前该 Release 必须存在。
- 同一版本、同一平台的 zip 和 manifest 不允许覆盖；构建前检查已有资产及源码版本，版本必须与 SDK 内部版本一致。不同版本保留在同一 Release 中。每个 zip 旁还会有同版本 manifest，记录版本、输入 ref、实际解析到的 DXC commit、构建时间与 SHA256。
- Windows 和 macOS 工作流失败时会额外上传 Actions artifact 作为一天期的排障备份。

## 本地 Windows 构建

使用 Visual Studio 的 ClangCL toolset 构建：

```powershell
pwsh -File .\build_win_x64.ps1 -ProjectDir F:\path\to\DirectXShaderCompiler -UseClangCl
```

RadRay SDK 包由 fork 自带的 `utils/package_radray_sdk.py` 生成。各平台包装脚本构建 dxcompiler/dxc/dxildll，并调用统一打包器；
从源码读取版本，拒绝错误文件名和覆盖已有包，不清空产物目录。Windows 的 `-ExistingBuild`、macOS 的
`--existing-build` 可复用已配置目录；仍执行增量构建。并行度默认 4，可用 `-Parallel` / `--parallel` 调整。
生成包不代表平台验收已执行，manifest 应只记录实际执行的验证。

## 本地 Linux x64 构建

准备 CMake、Ninja、GCC（`gcc` 和 `g++`）和 Python 3.10+。DXC 源码需要包含 Linux RadRay 扩展工厂、
SDK 打包和 CMake 导出支持，并已检出对应的 Git 子模块。在 Linux 或 WSL2 中运行：

```bash
bash build_linux_x64.sh --project-dir ~/src/DirectXShaderCompiler --parallel 8
```

默认使用 fork 下的 `build-linux-x64-gcc/` 做增量 Release 构建，可用 `--build-dir`、`--config` 和
`--artifacts-dir` 指定目录或配置。脚本解压 SDK，用包内的 `dxc` 和通过 `find_package(RadRayDXC)`
链接的程序检查扩展 ABI、编译 compute shader，并读取 DXIL、SPIR-V 和重复编译的元数据。
验收通过后，脚本将 ZIP 写入 `artifacts/` 并打印 SHA256。同名 ZIP 已存在时保留原文件。

## 下载

- 对外分发请从 GitHub **Releases** 页面下载 `latest` 中所需版本的资产；文件名中包含版本，因此可直接作为稳定下载路径的一部分，例如：
  - `https://github.com/ksgfk/dxc-autobuild/releases/download/latest/dxc-windows-x64-1.9.2609.radray.5.zip`
  - `https://github.com/ksgfk/dxc-autobuild/releases/download/latest/dxc-macos-arm64-1.9.2609.radray.5.zip`
- Linux CI 成功后也可以从对应的 Actions 运行下载测试包。
