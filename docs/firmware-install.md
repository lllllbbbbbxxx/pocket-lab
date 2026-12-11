# StickS3 固件：编译、备份、安装与恢复

2026-12-11，用户明确授权“允许，切换为 Pocket Lab”后，已备份整片Flash，并只替换app0应用。烧录返回0、数据哈希校验成功，串口已确认 `pocketlab-0.1.0` 启动。没有重写bootloader、分区表、NVS或OTA数据。真实iPhone BLE双向操作、关机开机自动恢复和持续采集已实测，冻结最低H01–H03通过；附加未实测项见[本次硬件交接记录](evidence/stage-f-hardware-handoff.md)。

旧鼠标/快捷键项目的本机源码、配置与构建产物仍在原处，另有 `PocketLab/backups/airmouse-local-recovery-20261211-200828/` 副本；整片设备备份在 `PocketLab/backups/sticks3-full-flash-20261211-201010/`。下面的命令是以后复现用的教程，当前不需要重复烧录；恢复旧程序或再次覆盖应按届时授权执行。

## 编译（不接硬件也能做）

在包含原 `PocketLab_Codex_MVP.md` 的仓库根目录：

```sh
PocketLab/scripts/firmware-test
PocketLab/scripts/firmware-build
```

前者用 Mac C++ 编译器运行生产协议测试，包含 AddressSanitizer / UndefinedBehaviorSanitizer。后者仅调用 `pio run`，不会上传。每次编译保存 `PocketLab/docs/evidence/firmware-build-时间.log`、`.json`，成功时还保存 ELF section 报告。

本机复用 `.venv/bin/pio`、`.pio-core` 里的编译器，以及精确锁定的官方库缓存；新工程的产物只在 `PocketLab/firmware/sticks3/.pio`。复制到另一台 Mac 后，可安装 Python 3、`python3 -m venv .venv`、`.venv/bin/python -m pip install platformio==6.2.0`，再运行脚本。首次构建会下载 `platformio.ini` 中固定的官方库。没有引入额外 JSON、Wi-Fi、脚本引擎或图形框架依赖。

固件产物是 `PocketLab/firmware/sticks3/.pio/build/pocketlab-sticks3/firmware.bin`。每次资源报告同时列出链接器 Flash 占用与实际二进制大小：它们是不同口径。静态 RAM 余量也不是设备运行后的空闲堆。

## 1. 确认设备与恢复材料

1. 保留原项目整个目录，尤其原 `.pio/build/m5stack-sticks3` 下的 `firmware.bin`、`firmware.elf`、`partitions.bin` 和 `bootloader.bin`。不要先在原目录重新编译，因为这会替换旧产物。
2. USB 数据线接入 StickS3。下列命令仅列出端口，不打开端口：

   ```sh
   .venv/bin/python -m serial.tools.list_ports -v
   ```

3. 找到对应 Espressif / StickS3 的 USB 端口，通常是 `/dev/cu.usbmodem...`。不要使用蓝牙端口。当前插入设备的身份必须现场确认，旧日志中的端口号不能直接照抄。
4. 官方下载模式：长按侧面**电源键**约 2 秒，绿色 LED 闪烁后松开。它不是正面 A 键；这一步会中断当前固件。见[官方 StickS3 烧录说明](https://docs.m5stack.com/en/arduino/m5sticks3/program)。

## 2. 先备份整片 Flash

下面以端口变量为例，先手动替换为本次枚举的端口。备份会切入下载模式并重启设备，但不会写 Flash。不要在使用鼠标功能时执行。备份可能含旧固件内的 Wi-Fi 凭据，应保存在私人目录，不上传到公共仓库。

```sh
STICKS3_PORT=/dev/cu.usbmodemREPLACE_ME
mkdir -p PocketLab/backups
chmod 700 PocketLab/backups
.venv/bin/python .pio-core/packages/tool-esptoolpy/esptool.py \
  --chip esp32s3 --port "$STICKS3_PORT" --baud 460800 \
  read_flash 0x0 0x800000 PocketLab/backups/sticks3-before-pocketlab.bin
chmod 600 PocketLab/backups/sticks3-before-pocketlab.bin
shasum -a 256 PocketLab/backups/sticks3-before-pocketlab.bin
```

检查命令成功、备份恰好 8,388,608 bytes，并将 SHA-256 保存到私人备份记录。保留至少一份额外副本。若设备启用了 Flash 加密或 Secure Boot，先停止，不能假定原始备份可恢复；本项目没有开启这些设置。

本次实际整片备份为 `PocketLab/backups/sticks3-full-flash-20261211-201010/sticks3-before-pocketlab.bin`，8,388,608 bytes，SHA-256 为 `eacabe293c3c1e58a4dd898c39e65fbc73ee69eb3cbb71428d03f5e007f425e2`。安全查询确认 Secure Boot / Flash Encryption 均关闭。今后重新备份请使用新的文件名，保留这份切换前快照。

## 3. 核对分区，不为扩容改表

从备份中提取原分区表，整个操作只读取本地文件：

```sh
python3 - <<'PY'
from pathlib import Path
backup = Path('PocketLab/backups/sticks3-before-pocketlab.bin').read_bytes()
assert len(backup) == 0x800000
Path('PocketLab/backups/original-partitions.bin').write_bytes(backup[0x8000:0x9000])
PY
.venv/bin/python .pio-core/packages/framework-arduinoespressif32/tools/gen_esp32part.py \
  PocketLab/backups/original-partitions.bin
```

本工程沿用官方 `default_8MB.csv`：app0 为 `0x10000` / `0x330000`，app1 为 `0x340000` / `0x330000`。只有确认原设备布局吻合，并确认启动中的应用确实是 app0 时，才可使用下面的 app0 安装命令。原鼠标项目没有 OTA 升级，通常是 app0；仍需现场核实。若分区或启动槽与预期不同，先停止，不覆盖分区表、不随意更改 otadata、不执行完整 `pio upload`。

使用提供的只读检查器即可检查本地备份，不会再次打开硬件：

```sh
python3 PocketLab/scripts/firmware-inspect-backup PocketLab/backups/sticks3-before-pocketlab.bin
```

它核对备份长度、分区 MD5、完整默认布局、app0 镜像头及 OTA 数据是否全为 `0xFF`。`LAYOUT_OK_DEFAULT_APP0` / 退出码 0 表示通过该工具支持的空 OTA 数据检查。依据 [ESP-IDF OTA 文档](https://docs.espressif.com/projects/esp-idf/en/v4.4.2/esp32/api-reference/system/ota.html)，标准 bootloader 在 OTA 数据为空且没有 factory 分区时选择第一个 OTA 槽，即此布局的 app0。它不能识别自定义 bootloader，备份布局检查也不能代替真实启动观察。遇到非空 OTA 数据、未知布局、MD5 不符或加密标记，脚本以 `BLOCKED` / 退出码 2 停止，必须补充人工核查，不猜测、不修改元数据。

**本次的非空 OTA 数据已单独复核，检查器未改动，原退出码 2 保留。** 设备备份中的 bootloader、完整分区表、8,192-byte OTA 数据，分别与旧工程/本机官方模板逐字节一致；app0 也与保存的旧应用完全一致。两份 OTA 记录序号为 `[1,0]`、CRC 均有效，标准 IDF 4.4.7 选择有效序号 1，再由 `(1-1)%2=0` 得到 app0。证据为备份目录中的 `offline-restore-verification.json`，并经过独立复核；这不是把任何 `BLOCKED` 自动当作通过。[官方记录选择代码](https://github.com/espressif/esp-idf/blob/v4.4.7/components/bootloader_support/src/bootloader_common_loader.c#L37)、[槽位映射代码](https://github.com/espressif/esp-idf/blob/v4.4.7/components/bootloader_support/src/bootloader_utility.c#L363)。

## 4. 授权后只替换 app0

先关闭占用串口的监视器，确认完整备份存在。以下是本次获授权后执行的应用写入方式；它会覆盖旧应用，当前设备已经安装好，无需再运行：

```sh
.venv/bin/python .pio-core/packages/tool-esptoolpy/esptool.py \
  --chip esp32s3 --port "$STICKS3_PORT" --baud 460800 \
  write_flash --flash_mode keep --flash_freq keep --flash_size keep \
  0x10000 PocketLab/firmware/sticks3/.pio/build/pocketlab-sticks3/firmware.bin
```

只写应用起点，保留原 bootloader、分区表、NVS 与 OTA 数据。若写入失败，保留错误日志，不执行 erase_flash 作为默认修复。若设备仍在下载模式，按官方说明单击电源键复位。

安装后应在屏幕看到 `Pocket Lab v0.1 BLE ready`，iPhone App 的真实设备入口能扫描到自有 Service。文字出现只是固件启动证据，必须继续完成 H01–H03 才算通过真实 BLE 双向通信验收。

## 5. 实机日志和运行内存

授权安装后，串口日志命令为：

```sh
.venv/bin/pio device monitor --port "$STICKS3_PORT" --baud 115200 --filter time
```

打开串口可能触发复位，因此不要与 BLE 连续 60 秒测试同时开启/关闭。先打开监视器再建立 BLE 会话。日志包含 `[BOOT]`、`[CONNECTION]`、`[RX]`、`[ERROR]` 与 `[MEMORY]`。

App 调用 `device.memory` 时，固件当场读取 `ESP.getFreeHeap()`、`getMinFreeHeap()`、`getFreePsram()`，以及完整事件丢弃数 `tx_dropped`；串口额外输出 `getMaxAllocHeap()`。本次启动时读到 `heap_free=231816`、`psram=8386231`；后者是容量接口返回值，**不是剩余 PSRAM**。

本次148.348秒真实采集前，串口为heap_free/min/largest **227592 / 226228 / 217076 bytes**；采集后BLE响应为heap_free/min **227728 / 225820 bytes**，稍后串口为 **227588 / 225820 / 217076 bytes**。前后psram_free均 **8386051 bytes**、tx_dropped均 **0**。BLE响应与串口在不同时间点读取，临时分配会改变瞬时空闲堆，不能用差值证明无内存泄漏；原始证据见[H03记录](evidence/stage-f-hardware-handoff.md)。

首次被动串口读取没有收到字节，不能据此判定启动失败。之后使用 USB RTS 复位取得了启动日志；过程中的 Python `intelhex` 导入错误与恢复步骤完整保留在交接证据中，没有因此再次烧录。

## 6. 恢复旧程序

若只替换了 app0 且保留原构建产物，可经你确认后把原 `firmware.bin` 写回原应用起点。旧 `.pio/build` 的文件可能含网络凭据，不分享给第三方。

```sh
.venv/bin/python .pio-core/packages/tool-esptoolpy/esptool.py \
  --chip esp32s3 --port "$STICKS3_PORT" --baud 460800 \
  write_flash 0x10000 .pio/build/m5stack-sticks3/firmware.bin
```

整片恢复只在必要时、核对设备身份与备份 SHA-256 后明确授权执行；它会同时恢复旧 NVS、蓝牙配对和分区布局：

```sh
.venv/bin/python .pio-core/packages/tool-esptoolpy/esptool.py \
  --chip esp32s3 --port "$STICKS3_PORT" --baud 460800 \
  write_flash 0x0 PocketLab/backups/sticks3-before-pocketlab.bin
```

不需要先 erase_flash。恢复后现场验证原鼠标/快捷键功能，不能仅凭命令退出 0 宣称交互已恢复。
