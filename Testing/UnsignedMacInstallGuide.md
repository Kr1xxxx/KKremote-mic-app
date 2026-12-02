# 无线麦 SayAll 无签名公开版 macOS 安装与实测手册

## 1. 适用范围与构建身份声明

- **适用版本与分支**：`2.0.15`（当前开发分支 `feat/**` 或已合入的 `main` 分支，具体构建提交见 Artifact 名称、GitHub Actions Summary 与应用内 `Info.plist`（`SayAllSourceCommit`），产物完整性校验见 `SHA256SUMS.txt`）
- **支持平台**：
  - 默认目标：**Apple Silicon Mac（macOS 14.0 及以上，`arm64`）**
  - 可选目标：**Intel Mac（macOS 13.0 及以上，`x86_64`）**
- **构建通道与签名身份（如实声明）**：
  - 本手册对应的构建为 **个人开发自用无签名公开构建（`SayAllBuildChannel=public`、`SayAllPrivateArtifactsIncluded=false`、`CODE_SIGN_IDENTITY="-"`）**。
  - 产物采用本机/云端 ad-hoc 签名，**未经过 Developer ID 签名，也未经过 Apple 公证（Notarization）**；仅供构建者与个人在自己的 Mac 上自用测试，不作为面向公众的正式签名发布包。
- **公开版支持能力范围**：
  - **控制来源**：小米蓝牙遥控器 2 / 2 Pro、Mac 本机麦克风（无需私有组件即可完整运行）。
  - **语音与虚拟麦克风链路**：内建豆包兼容 USB 虚拟麦克风驱动（`MiRemoteV2ch.driver`，全新安装显示为 **`SayAll`**，历史安装升级沿用 **`MiRemoteV 2ch`**），可与 `BlackHole 2ch` 等第三方音频驱动无冲突共存。
  - **默认界面**：点击菜单栏图标默认展开紧致浮窗面板（支持浅色/深色外观与可拖拽独立浮窗），中文为默认界面文案，同时保留完整设置窗口入口。

---

## 2. 获取与安装方式（两条路径）

### 方式一：下载 GitHub Actions 云端无签名产物安装（推荐，无需本机安装 Xcode）

1. **触发或打开云端构建**：
   - 推送代码到 `feat/**` 分支会自动触发工作流 **`macOS Unsigned Public Build`**（`.github/workflows/mac-unsigned-build.yml`），也可在 GitHub 仓库的 **Actions** 页面手动点击 **Run workflow**（默认 `release_variant=apple-silicon`、`runner=macos-26`、`run_tests=true`）。
   - 等待工作流全部步骤通过后，在页面底部的 **Artifacts** 区域下载 `sayall-macos-unsigned-apple-silicon-<commit-sha>`（Intel 机型选择 `intel` 产物）。
2. **解压并校验 SHA-256 完整性**：
   - 下载的 Artifact 解压后包含：
     - `SayAll-<version>-<build>[-Intel]-unsigned.dmg` 及 `.dmg.sha256`（挂载后内含 `Install SayAll.pkg` 或 Intel 版 `Install SayAll Intel.pkg`）
     - `SayAll-macOS-unsigned.zip`（内含 `SayAll.app`、`Install SayAll[ Intel]-unsigned.pkg`、`Uninstall SayAll[ Intel].pkg`、`MiRemoteV2ch.driver`、`README-INSTALL.txt`）
     - `SHA256SUMS.txt`
   - 在终端进入下载目录执行校验：
     ```bash
     cd ~/Downloads/sayall-macos-unsigned-*
     shasum -a 256 -c SHA256SUMS.txt
     ```
   - 确认输出均为 `OK`。
3. **解除 macOS 下载隔离属性（Quarantine）**：
   - 因产物为无签名/ad-hoc 签名且未公证，直接双击可能触发 Gatekeeper 提示「无法验证开发者」或「已损坏」。请先清除隔离属性：
     ```bash
     xattr -dr com.apple.quarantine ~/Downloads/sayall-macos-unsigned-*
     ```
   - 如果采用解压 `SayAll-macOS-unsigned.zip` 的方式，推荐使用 macOS 原生 `ditto` 解压（与云端打包方式一致，不产生 `__MACOSX` 残留），解压后再对解压目录执行一次隔离清除：
     ```bash
     ditto -x -k SayAll-macOS-unsigned.zip ~/Downloads/
     # 备选：unzip -q SayAll-macOS-unsigned.zip -d ~/Downloads/
     xattr -dr com.apple.quarantine ~/Downloads/SayAll-macOS-unsigned
     ```
   - **图形界面备选放行方式**：按住 `Control` 键点击安装包或 `SayAll.app` 选择 **打开**；若仍被拦截，前往 **系统设置 → 隐私与安全性 → 安全性**，点击底部的 **仍要打开**。
4. **安装 App 与豆包兼容虚拟麦克风驱动（二选一）**：
   - **推荐（一键安装包）**：双击挂载 `.dmg` 后运行其中的 `Install SayAll.pkg`（Intel 版为 `Install SayAll Intel.pkg`），或直接打开解压目录中的 `Install SayAll-unsigned.pkg`（Intel 版为 `Install SayAll Intel-unsigned.pkg`；也可命令行执行 `sudo installer -pkg ~/Downloads/SayAll-macOS-unsigned/Install\ SayAll-unsigned.pkg -target /`，Intel 机型替换为 `Install\ SayAll\ Intel-unsigned.pkg`）。
     - 安装器会自动将 `SayAll.app` 安装到 `/Applications/SayAll.app`，将 `MiRemoteV2ch.driver` 安装到 `/Library/Audio/Plug-Ins/HAL/MiRemoteV2ch.driver`，并自动重启 `coreaudiod`。
   - **手动分步安装（备选）**：
     ```bash
     ditto ~/Downloads/SayAll-macOS-unsigned/SayAll.app ~/Applications/SayAll.app
     xattr -dr com.apple.quarantine ~/Applications/SayAll.app
     sudo ditto --noqtn ~/Downloads/SayAll-macOS-unsigned/MiRemoteV2ch.driver /Library/Audio/Plug-Ins/HAL/MiRemoteV2ch.driver
     sudo chown -R root:wheel /Library/Audio/Plug-Ins/HAL/MiRemoteV2ch.driver
     sudo killall coreaudiod
     ```
5. **授予必需的系统权限（TCC）**：
   - 首次启动 `SayAll.app` 后，依次在 **系统设置 → 隐私与安全性** 中勾选 **SayAll**：
     - **输入监控（Input Monitoring）**：用于接收小米蓝牙遥控器 2 / 2 Pro 按键事件。
     - **辅助功能（Accessibility）**：用于发送 `Fn` 等语音快捷键与遥控器自定义按键动作。
     - **蓝牙（Bluetooth）**：用于连接并维持小米蓝牙遥控器通信。
     - **麦克风（Microphone）**：用于 Mac 本机麦克风模式及语音音频采集。
   - **ad-hoc 签名重装 TCC 说明**：由于无签名构建使用 ad-hoc 签名，每次重新编译后二进制 CDHash 会变化；若覆盖安装新版后发现按键或权限不生效，请在 **系统设置 → 隐私与安全性** 中先取消勾选（或用 `-` 删除旧条目），再重新添加并勾选新的 `SayAll.app`，随后重启 App。

---

### 方式二：在 Mac 本机一键编译并安装（零 Gatekeeper 隔离属性）

本机编译产物直接由本地工具链生成，不携带浏览器下载的 `com.apple.quarantine` 隔离属性。

1. **本机环境要求**：
   - Apple Silicon Mac（macOS 14.0+）；Intel Mac 需 macOS 13.0+（`scripts/package-local-test-app.sh` 会按 `uname -m` 自动切换 `intel`，驱动与打包脚本需显式传入 `RELEASE_VARIANT=intel`）。
   - 已安装包含 **Swift 6.2+** 的 Xcode（通过 `xcode-select -p` 与 `swift --version` 确认）。
   - 已安装 `git` 与 `ripgrep`（`command -v rg || brew install ripgrep`）。
   - 首次编译需要可访问 GitHub（拉取公开依赖 `Sparkle` 与 `BlackHole v0.7.1`）。
2. **本机一键编译并安装命令**（遵守仓库 SwiftPM `--disable-keychain` 规范）：
   - **Apple Silicon Mac（默认）**：
     ```bash
     cd /path/to/KKremote-mic-app
     SAYALL_PRIVATE_PLATFORM_MODE=public ./scripts/package-local-test-app.sh \
       && CODE_SIGN_IDENTITY="-" ./scripts/build-doubao-driver.sh \
       && sudo ./scripts/install-doubao-driver.sh
     ```
   - `scripts/package-local-test-app.sh` 默认走公开模式（`SayAllBuildChannel=public`）与 ad-hoc 签名，自动递增 `CFBundleVersion`（不改动仓库 `Resources/Info.plist`），优先替换 `~/Applications/SayAll.app`（失败时回退到 `~/Downloads/SayAll-test/SayAll.app`）并校验启动。
   - `scripts/build-doubao-driver.sh` 默认构建并 ad-hoc 签名 Apple Silicon 产物 `dist/MiRemoteV2ch.driver`（显示名 `SayAll`）及历史兼容变体 `dist/legacy/MiRemoteV2ch.driver`（显示名 `MiRemoteV 2ch`）。
   - `sudo ./scripts/install-doubao-driver.sh` 仅读取 Apple Silicon 路径 `dist/MiRemoteV2ch.driver`（或历史兼容路径 `dist/legacy/MiRemoteV2ch.driver`），安装至 `/Library/Audio/Plug-Ins/HAL/MiRemoteV2ch.driver`、校验签名并重启 `coreaudiod`（若目标路径已存在驱动，会按安全策略提示而非强制覆盖）。
   - **Intel Mac（`RELEASE_VARIANT=intel`）**：
     - 先运行 `SAYALL_PRIVATE_PLATFORM_MODE=public ./scripts/package-local-test-app.sh` 与 `RELEASE_VARIANT=intel CODE_SIGN_IDENTITY="-" ./scripts/build-doubao-driver.sh`（产物写入 `dist/intel/`）。
     - 因 `scripts/install-doubao-driver.sh` 仅读取 `dist/MiRemoteV2ch.driver`，Intel 机型可通过下方 `RELEASE_VARIANT=intel` 打包命令生成并运行 `dist/intel/Install SayAll Intel-unsigned.pkg`，或手动安装 `dist/intel/MiRemoteV2ch.driver`：
       ```bash
       sudo ditto --norsrc --noextattr --noqtn --noacl dist/intel/MiRemoteV2ch.driver /Library/Audio/Plug-Ins/HAL/MiRemoteV2ch.driver
       sudo chown -R root:wheel /Library/Audio/Plug-Ins/HAL/MiRemoteV2ch.driver
       sudo killall coreaudiod
       ```
   - 如需在本地一并生成无签名 `.pkg` 与 `.dmg`（Intel 机型在两条命令前均加上 `RELEASE_VARIANT=intel`，产物输出至 `dist/intel/`）：
     ```bash
     SAYALL_PRIVATE_PLATFORM_MODE=public CODE_SIGN_IDENTITY="-" INSTALLER_SIGNING_IDENTITY="-" \
       REQUIRE_DEVELOPER_ID_SIGNING=0 ./scripts/build-doubao-driver-pkg.sh
     BUILD_COMPONENTS=0 SAYALL_PRIVATE_PLATFORM_MODE=public CODE_SIGN_IDENTITY="-" \
       INSTALLER_SIGNING_IDENTITY="-" REQUIRE_DEVELOPER_ID_SIGNING=0 \
       DMG_FILENAME_SUFFIX="-unsigned" ./scripts/build-dmg.sh
     ```

---

## 3. 测试前准备

1. 记录本机系统信息：
   ```bash
   sw_vers && uname -m
   ```
2. 退出所有正在运行的 `SayAll` 实例，确认 `/Library/Audio/Plug-Ins/HAL/` 中现有驱动清单（如有 `BlackHole 2ch` 记下其存在状态以验收无破坏共存）：
   ```bash
   ls -la /Library/Audio/Plug-Ins/HAL/
   ```
3. 准备目标语音工具与硬件：
   - 已安装并登录 **豆包** 桌面端；在 macOS **系统设置 → 键盘** 中将「按下 🌐 键以」设为「无操作」，避免与 `Fn` 语音快捷键冲突。
   - 准备 **小米蓝牙遥控器 2 / 2 Pro**（已在 macOS 蓝牙中配对）与/或使用 **Mac 本机麦克风**。
   - 准备任意可编辑文本输入框（如备忘录、终端或浏览器文本框）用于核验真实文字上屏。

---

## 4. 独立验证用例（逐步操作、预期结果与失败判定）

> 请逐项在独立状态下实测并记录结果；禁止仅写“功能正常”。

### 用例 1：无签名产物完整性、构建身份与 Gatekeeper 放行

- **操作步骤**：
  1. 执行 `shasum -a 256 -c SHA256SUMS.txt`（云端产物）与 `codesign --verify --deep --strict /Applications/SayAll.app`（或 `~/Applications/SayAll.app`）。
  2. 检查构建身份元数据：
     ```bash
     plutil -extract SayAllBuildChannel raw -o - /Applications/SayAll.app/Contents/Info.plist
     plutil -extract SayAllPrivateArtifactsIncluded raw -o - /Applications/SayAll.app/Contents/Info.plist
     ```
  3. 解除 quarantine 后启动 `SayAll.app`。
- **预期结果**：
  - SHA-256 全部通过；`codesign --verify --deep --strict` 返回退出码 `0`。
  - `SayAllBuildChannel` 为 `public`，`SayAllPrivateArtifactsIncluded` 为 `false`。
  - 菜单栏正常出现无线麦 SayAll 图标，无崩溃弹窗。
- **失败判定**：
  - 校验失败、签名验证报错、启动即闪退或 `SayAllBuildChannel` 不是 `public`。

### 用例 2：默认紧致浮窗 UI（浅色 / 深色外观）与独立浮窗切换

- **操作步骤**：
  1. 在浅色外观下点击菜单栏图标展开默认紧致浮窗，检查顶部状态栏、主开关、设备/音频选择、录音时长设置、快捷映射区、方向键区及底部操作入口。
  2. 切换 macOS 外观为深色模式，重新打开浮窗核验文字对比度、图标与卡片层次。
  3. 切换为独立置顶浮窗模式，拖拽至屏幕其他位置并测试打开完整设置窗口再返回。
- **预期结果**：
  - 默认直接呈现紧致浮窗形态，中文文案无截断、无重叠、浅深色均清晰可读。
  - 独立浮窗可平滑拖拽并保持响应，点击设置入口可正常打开完整设置页且数据一致。
- **失败判定**：
  - 默认界面未展示紧致浮窗、文字裁切/对比度不可辨、深色模式发白/发黑、切换独立浮窗崩溃或无法关闭。

### 用例 3：主开关（Master Toggle）启停与状态同步

- **操作步骤**：
  1. 保持浮窗开启，关闭主开关。
  2. 按下小米蓝牙遥控器语音键与普通方向键/映射键，观察响应。
  3. 重新开启主开关，再次按下方向键与语音键。
- **预期结果**：
  - 主开关关闭后，遥控器事件与语音链路立即停止触发，浮窗状态与菜单栏状态同步反映为已停用。
  - 重新开启后立即恢复响应，无需重启 App。
- **失败判定**：
  - 关闭主开关后仍误触快捷键或语音输入，或重新开启后无法恢复必须重启 App。

### 用例 4：豆包兼容虚拟麦克风 `SayAll` + `Fn` 语音上屏（首字低延迟 & 尾字完整）

- **操作步骤**：
  1. 确认系统与豆包音频列表：运行 `system_profiler SPAudioDataType | grep -E "SayAll|MiRemoteV 2ch|Transport"`，并完全退出重启豆包。
  2. 先用 QuickTime Player（`文件 → 新建音频录制`，输入选 **`SayAll`**）按住语音键说话，确认电平条实时跳动。
  3. 在 无线麦 SayAll 中选择虚拟音频输出 **`SayAll`**（历史升级选 **`MiRemoteV 2ch`**），在豆包麦克风设置中也选择 **`SayAll`**，语音快捷键设为 `Fn`。
  4. 将光标置于前台可编辑输入框中，使用小米蓝牙遥控器 2 / 2 Pro 执行以下四组实测：
     - **A（首字低延迟）**：按下语音键后立即开口说短句（例如「测试首字响应」），观察进入收音状态与首字出现速度。
     - **B（正常松键尾字完整）**：说一句 10–15 字完整句子，说完最后一个字后自然松开语音键。
     - **C（连续快速会话）**：连续执行 5 次短促按下/说话/松键，间隔 < 1 秒。
     - **D（后台焦点切换）**：切换焦点至另一前台应用输入框后重复 A/B。
- **预期结果**：
  - QuickTime 电平条有明显波形；`SayAll` 音频设备传输类型为 USB 且与 `BlackHole 2ch` 正常共存。
  - 按下语音键立即进入收音（无双击等待或长按阈值延迟），首字快速出现。
  - 正常松键后尾音与最后一个字完整上屏，无提前 flush/截断。
  - 连续 5 次会话均稳定收尾，无卡键、无串音、无漏字。
- **失败判定**：
  - 豆包列表中找不到 `SayAll`、QuickTime 无电平、按下语音键明显卡顿漏首字、松键丢失尾字、连续会话卡死或触发系统听写弹窗。

### 用例 5：50 秒→60 秒录音提示浮窗（Advisory HUD）与「调位置」

- **操作步骤**：
  1. 在界面点击 **调位置**，拖拽录音提示浮窗到屏幕自定义区域（例如屏幕右上角或中下方）并保存。
  2. 持续按住语音键超过 50 秒，观察 50 秒倒计时预警提示至 60 秒区间显示行为。
  3. 松键结束录音后，再次开启一次长录音，确认 HUD 停留在已保存的自定义位置。
- **预期结果**：
  - **调位置** 预览可自由拖动且位置持久化保存；到达 50 秒预警阈值时 HUD 准时出现并平滑提示至 60 秒，不抢占前台应用输入焦点。
  - 结束语音会话后 HUD 及时收起。
- **失败判定**：
  - 50 秒后未提示、HUD 抢夺焦点导致文字无法上屏、自定义位置重启后丢失或 HUD 残留不消失。

### 用例 6：快捷按键映射与方向键（D-pad）交互

- **操作步骤**：
  1. 在浮窗快捷映射区检查并修改一个普通按键（如返回键、主页键或音量键）为常见动作（例如复制/粘贴、滚动或媒体控制）。
  2. 在前台应用中分别短按方向键（上/下/左/右/确认）与已映射的快捷按键，再测试按住方向键连发。
- **预期结果**：
  - 方向键短按即时生效、按住稳定连发、松键立即停止连发无粘连；自定义映射动作准确执行且重启 App 后配置保留。
- **失败判定**：
  - 按键无响应、连发失控无法停止、语音键被误绑双击/长按附加动作，或修改配置重启后丢失。

### 用例 7：Mac 本机麦克风回退模式（无遥控器环境）

- **操作步骤**：
  1. 断开或关闭小米蓝牙遥控器，将控制/采集来源切换为 **Mac 本机麦克风**。
  2. 按界面或快捷键触发语音采集说话并观察豆包文字上屏。
- **预期结果**：
  - 无需实体遥控器即可明确显示当前使用 Mac 本机麦克风（绝不静默伪装为遥控器连接），音频正常送入虚拟麦克风并在豆包中准确转写上屏。
- **失败判定**：
  - 断开遥控器后界面仍谎称已连接、无法切换至 Mac 麦克风、无收音或崩溃。

### 用例 8：空闲 CPU 与内存占用核验

- **操作步骤**：
  1. 启动无线麦 SayAll 并关闭浮窗（仅在菜单栏驻留），保持 3 分钟无按键和语音操作。
  2. 打开「活动监视器」或运行以下命令采样 3 次（每次间隔 30 秒）：
     ```bash
     ps -o pid,%cpu,rss,comm -p "$(pgrep -x RemoteMic)"
     ```
- **预期结果**：
  - 空闲驻留期间 CPU 占用维持低位（常态接近 `0%–2%`，无持续轮询飙高），常驻内存（RSS）稳定不持续泄漏增长。
- **失败判定**：
  - 空闲状态 CPU 持续高于 10% 或 RSS 在静置期间持续单调上涨。

### 用例 9：权限撤销恢复与休眠唤醒恢复

- **操作步骤**：
  1. 在 **系统设置 → 隐私与安全性** 中临时取消勾选 **辅助功能** 或 **输入监控**，尝试触发语音或按键。
  2. 重新勾选权限并按提示重启 App，再次测试语音与按键。
  3. 让 Mac 休眠 1 分钟后唤醒，重新按下小米蓝牙遥控器按键。
- **预期结果**：
  - 权限缺失时如实展示受阻状态与引导（不把失败伪装为成功）；恢复授权后功能正常回归。
  - 休眠唤醒后遥控器与虚拟麦克风链路自动恢复或给出清晰重连提示，无卡死。
- **失败判定**：
  - 权限缺失仍提示成功、重授权后永久失效，或休眠唤醒后进程无响应。

### 用例 10：安全卸载与环境恢复

- **操作步骤**：
  1. 按安装方式选择对应卸载路径：
     - **完整卸载（推荐）**：运行 `Uninstall SayAll.pkg`（Intel 版为 `Uninstall SayAll Intel.pkg`）。该卸载器会将 `/Applications/SayAll.app` 与 `/Library/Audio/Plug-Ins/HAL/MiRemoteV2ch.driver` 移入废纸篓并重启 `coreaudiod`，不触碰第三方驱动（如 `BlackHole 2ch`）或用户设置（若通过方式二安装到 `~/Applications/SayAll.app`，请手动将该 App 移入废纸篓）。
     - **仅卸载虚拟麦克风驱动（仓库辅助脚本）**：在仓库目录执行 `sudo ./scripts/uninstall-doubao-driver.sh`。该脚本**仅**通过 `rm -rf` 直接删除 `/Library/Audio/Plug-Ins/HAL/MiRemoteV2ch.driver` 并重启 `coreaudiod`，不会移入废纸篓，也不会触碰 `SayAll.app`（如需卸载 App 请另行手动将 `SayAll.app` 移入废纸篓）。
  2. 检查 `/Library/Audio/Plug-Ins/HAL/` 与系统声音输入设备列表。
- **预期结果**：
  - 使用 `Uninstall SayAll.pkg` / `Uninstall SayAll Intel.pkg` 时，`/Applications/SayAll.app` 与 `MiRemoteV2ch.driver` 移入废纸篓（不直接永久删除），且保留用户设置；使用 `sudo ./scripts/uninstall-doubao-driver.sh` 时，仅 `MiRemoteV2ch.driver` 被直接删除而 `SayAll.app` 保持原样。
  - 两条路径均会重启 `coreaudiod`，重启后 `SayAll` 虚拟设备消失，第三方驱动（如 `BlackHole 2ch`）保持完好不受影响。
- **失败判定**：
  - 卸载后驱动仍残留无法移除，或误删其他第三方音频驱动。

---

## 5. 日志与诊断收集方式

1. **运行日志路径**：
   - 公开无签名构建未注入诊断加密公钥，运行日志以脱敏明文写入：
     ```bash
     ~/Library/Logs/RemoteMic/runtime.log
     ```
     （目录权限 `0700`，文件权限 `0600`）。
   - 查看最近 100 行日志与语音耗时/完成状态：
     ```bash
     tail -n 100 ~/Library/Logs/RemoteMic/runtime.log
     ```
2. **安装器与驱动诊断命令**：
   ```bash
   grep 'DRIVER_NAMING' /var/log/install.log | tail -n 20
   ls -la /Library/Audio/Plug-Ins/HAL/MiRemoteV2ch.driver
   codesign -dvv /Applications/SayAll.app 2>&1
   system_profiler SPAudioDataType
   ```
3. **隐私与日志真实性检查**：
   - 确认日志中不包含用户口述文本、剪贴板内容、蓝牙设备硬件地址或第三方应用私有状态。
   - 确认语音会话日志如实记录按下到首包 PCM 耗时与结束原因（异常中断须显式记录 `completion=forced`，不得将入队误记为最终成功）。

---

## 6. 验证边界矩阵（自动化 / 代理检查 / 用户真实 Mac 实测）

> 符号说明：`✅ 已完成`、`⬜ 待执行`、`— 不适用`。其中「自动化」列标注已接入 GitHub Actions 工作流的门禁项；「代理检查」列记录已完成静态复核与云端 macOS CI 结果核对的条目，真机 Mac 验收统一保留在右侧用户实测列。

| 验证维度 | 自动化（GitHub Actions macOS CI） | 代理检查（Agent 静态与云端检查） | 用户真实 Mac 实测（待本机验收） |
| --- | --- | --- | --- |
| 仓库治理、边界、本地化与隐私锁校验 | ✅ `verify-repository-governance.sh`、`check-repository-boundaries.sh`、`verify-localizations.sh`、`verify-installer-privacy-policy.py` | ✅ 已在 Linux 开发环境复核治理、XML、YAML、隐私策略锁与脚本语法 | — |
| Swift 6.2 编译、单元测试与自测 | ✅ `swift test --disable-keychain`（含 `CompactPopoverE2ETests` 与 `BuildSigningTests`）+ `scripts/test.sh` | ✅ 已核对云端 macOS CI 工作流运行状态、Swift 6.2 编译与全量单测日志通过 | — |
| 无签名 App / Driver / PKG / DMG / ZIP 打包与结构校验 | ✅ `build-app.sh`、`verify-app.sh`、`build-doubao-driver.sh`、`verify-doubao-driver.sh`、`build-doubao-driver-pkg.sh`、`build-dmg.sh`、`codesign --verify --deep --strict` | ✅ 已核对云端 macOS CI 产出的 `SHA256SUMS.txt`、DMG/ZIP/PKG 结构、arm64 架构与 Artifact 完整性 | ⬜ 下载 Artifact 并本地复核 `shasum -a 256` |
| Gatekeeper 解除隔离与真实安装体验 | — | — | ⬜ `xattr -dr com.apple.quarantine`、`Install SayAll[ Intel]-unsigned.pkg` 与 TCC 四项授权 |
| 紧致浮窗 UI（浅深色）、独立浮窗与 50s→60s HUD 调位置 | ⬜ 仅覆盖逻辑/合约单测，非真实屏幕视觉验收 | — | ⬜ 实机目视核验布局、字号、对比度与拖拽持久化 |
| CoreAudio HAL 驱动加载与豆包真实语音上屏（首字快、尾字全） | — | — | ⬜ QuickTime 电平 + 小米蓝牙遥控器 2 / 2 Pro 与 Mac 麦克风实机豆包上屏 |
| 空闲 CPU / 内存占用、休眠唤醒与卸载恢复 | — | — | ⬜ 实机静置采样、休眠唤醒与 `Uninstall SayAll[ Intel].pkg` 验收 |
