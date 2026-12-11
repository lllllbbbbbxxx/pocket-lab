# 阶段 E — 真机交接

交接材料已经编写：

- `docs/iphone-install.md`：Xcode运行、Personal Team/签名、iPhone信任与Developer Mode、蓝牙权限、前台限制。
- `docs/firmware-install.md`：设备识别、旧项目保留、整片Flash备份、分区/启动条件核对、授权后的仅应用烧录、恢复和运行内存记录。
- `scripts/firmware-inspect-backup`：只读取指定的本地备份；不连接硬件、不写备份、不猜测非空OTA状态。合成文件测试记录在 `firmware-backup-inspector-test.json`。
- `docs/hardware-acceptance.md`：逐项保留H01/H02/H03，60秒数据、延迟、缺口、错误与runtime内存均有待填记录栏。
- `docs/code-reading-guide.md`：发送Hello、运动曲线、断线重连三条路径与三个短代码片段。

H01：NOT RUN。H02：NOT RUN。H03：NOT RUN。T02真实iOS权限/关蓝牙行为：NOT RUN。

阻塞条件：当前没有USB StickS3，已配对iPhone不可用，没有有效签名identity；用户明确未授权覆盖现有固件。本轮没有向用户索要秘密，也没有执行备份读Flash、串口连接、upload、erase、write_flash或分区变更。读取物理Flash虽然不写固件，也会中断原程序，因此只提供了操作步骤。

结论：交接文档完成，软件验证见各阶段报告；必须等用户设备和签名可用、明确同意切换固件后才能开展H01–H03。不得用模拟器、编译或代码审阅替代真机验收。
