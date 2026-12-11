# 阶段 D：固件与跨语言协议的实际记录

日期：2026-12-11。结论：固件源码与宿主协议测试已完成，PlatformIO 实际编译成功；真实 StickS3 运行与 BLE 测试 **NOT RUN**。

## 本阶段文件与边界

- `firmware/sticks3/include/LabProtocol.h`、`src/LabProtocol.cpp`：生产分帧、UTF-8/JSON 解析、消息信封、指令参数校验、响应编码及有界输出队列。
- `firmware/sticks3/src/main.cpp`：M5Unified/M5PM1 的 StickS3 初始化，LCD primitives、BMI270、A/B 按键、内存读取与 BLE GATT。
- `firmware/sticks3/test/protocol_test.cpp`：直接链接上述生产协议实现，读取冻结 `specs/fixtures/*.bin`。
- `scripts/firmware-build`：只编译；保留每次独立日志、源文件 SHA-256、资源快照和 ELF section 信息。
- `scripts/firmware-test`：Mac 原生 C++ 测试，开启 AddressSanitizer / UndefinedBehaviorSanitizer。
- `scripts/firmware-inspect-backup` 与 `docs/firmware-install.md`：本地备份检查与人工安全安装教程。

未查看原 Wi-Fi secret 文件；未改旧源码、配置或旧 `.pio/build`；未打开串口，未执行任何 upload / erase_flash / write_flash。无固件运行日志，因为没有安装本固件。

## 已实际执行的协议测试

命令（仓库根目录）：`PocketLab/scripts/firmware-test`，**退出码 0**。最终实际日志：[`firmware-host-test.log`](firmware-host-test.log)。7318 个断言全部通过，不以断言数量代替场景覆盖。

| 验收 | 实际覆盖 | 结果边界 |
|---|---|---|
| T08 / T15 | 全部 7 个原始二进制样本；每一切分点、逐字节 UTF-8、拼接多帧；同一生产编码器生成相同 framing bytes；请求/响应/事件语义 | PASS，宿主生产协议代码 |
| T09 | 0/1025 长度、1024 最大合法 JSON、无效 JSON / UTF-8 / version、转义与 surrogate、重复 key、类型错误、深度/token上限；首字节起 2 秒超时、计时回绕 | PASS，宿主生产协议代码 |
| T10 | 旧半帧 reset 后新帧独立解码 | PASS，固件协议层；真实 BLE 旧回调仍待 H02 |
| T13 / T14 | 8 帧输出上限，拥塞拒绝，删除未发送 IMU 帧，保留已发送半帧避免破坏字节流 | PASS，生产输出队列；真实 IMU/链路未测 |
| A03 | text/clear/pixel/line/rect/brightness/info/ping/imu/memory 参数解析，ASCII 限制、坐标/范围、转义及响应 ID 转义 | PASS，参数协议；LCD/传感器执行未测 |

iOS 共用的 LabCore 协议测试（Swift 侧 T15）由阶段 B 记录，在 Mac 上执行；本文件只描述 C++ 端证据。解析器使用固定 128 token、最多 12 层嵌套，字符串和数值临时对象受 1024-byte 输入上限约束；所有 v1 合法指令均远低于 token/深度边界。没有额外 JSON 库。

## 每次编译的真实资源记录

命令：`PocketLab/scripts/firmware-build`。脚本实际调用仓库 `.venv/bin/pio run --project-dir PocketLab/firmware/sticks3`，未指定 upload。

下列单位全部为 bytes；静态 RAM 的链接器容量为 327,680。Flash 列为 PlatformIO 的链接占用口径。

| 本次日志与 JSON 文件前缀 | 退出码 | Flash 占用 | app0 容量 | app0 链接余量 | 静态 RAM | 静态 RAM 余量 |
|---|---:|---:|---:|---:|---:|---:|
| `firmware-build-20261211-194650-985487` | 0 | 1,209,357 | 3,342,336 | 2,132,979 | 62,344 | 265,336 |
| `firmware-build-20261211-194919-656015` | 0 | 1,209,357 | 3,342,336 | 2,132,979 | 62,344 | 265,336 |
| `firmware-build-20261211-195112-740179` | 0 | 1,209,357 | 3,342,336 | 2,132,979 | 62,344 | 265,336 |

最终 [`firmware-build-20261211-195112-740179.json`](firmware-build-20261211-195112-740179.json) 读取了本次实际生成的 `partitions.bin`：app0/app1 均为 3,342,336 bytes，起点 0x10000 / 0x340000。没有改变官方默认分区。分区表 SHA-256：`1d9cca96de0fe07ad7fc0648b9878ddecd9ce565e38b589ad20fea698ed4c80c`。

最终 `firmware.bin`：**1,209,728 bytes**；按完整二进制扣除后 app0 剩余 **2,132,608 bytes**。SHA-256：`07a891e90ab4486ae129c3e7a6fa91638f5005ae025ca541bae4253fed9df728`。Flash/静态 RAM 余量不等于 runtime free heap。

首次编译记录的应用容量来自锁定 CSV 与 PlatformIO 大小检查；第二次起脚本额外解析实际分区二进制。前三次编译都保留独立日志，没有删除或重写失败结果。首次/第二次末尾的 PlatformIO 升级检查网络提示没有影响编译返回码；最终脚本关闭无关的升级检查，未关闭 TLS 校验。

PlatformIO 输出中的通用 DevKitC 板名 “No PSRAM” 是基础板定义名称；工程按官方 StickS3 配置启用 `qio_opi` 与 `BOARD_HAS_PSRAM`，源码额外检查实际 `board_M5StickS3`。硬件识别和 8MB PSRAM 是否成功要等真正运行，不能由编译通过推断。

## 实际实现，尚未硬件验证

- 手机 RX write-with-response，TX notify + CCCD；当前 peer MTU-3、最大 180 bytes 顺序切片，每次通知间隔至少 3ms。
- BLE callbacks 只写有界 RX chunk 队列和原子连接状态；主循环拥有显示、解析器、传感器及输出队列。generation 隔离旧 RX；不会因队列 reset 丢掉新连接首帧。
- 单 Central，不自动控制旁边设备；连接后能力查询只有 BMI270 初始化成功才报告 IMU。
- `imu.start` 以 request ID 标记 stream；断线停止，`imu.stop` 删除未发送事件，已开始帧先完整结束再回复 stop。
- `device.memory` 当场读取实际 heap/最低 heap/PSRAM，返回完整事件丢弃数；串口额外输出最大连续 heap。
- 有限缓冲、错误断开、明确返回设备执行响应。没有独立玩法业务、Wi-Fi、动态脚本或分区扩容。

H01 / H02 / H03、实际 10 Hz 收发能力、连续采集 60 秒、真实运行 heap/PSRAM，均为 **NOT RUN**。通知提交成功只表示 BLE 栈接受，不能当成手机已接收；最终以真机 App 记录与硬件观察联合验收。

## 本地备份检查器验证

[`firmware-backup-inspector-test.json`](firmware-backup-inspector-test.json) 是三份**合成本地文件**的测试：默认分区+空 otadata → 退出 0；非空 otadata → 退出 2 / BLOCKED；破坏分区 → 退出 2 / BLOCKED。没有读取任何真实 Flash。依据及操作步骤见 [`../firmware-install.md`](../firmware-install.md)。
