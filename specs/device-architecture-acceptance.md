# 多设备能力架构验收 v1（生产实现前冻结）

本标准只增加架构扩展验证，不降低 `acceptance-v1.md`、`protocol-v1.md` 和 H01–H03。基线为 `v0.1.0-ble-baseline`。新增测试及所有旧测试的SHA记录在 `DEVICE-ARCHITECTURE-FROZEN.sha256`，不得修改预期来迁就实现。

| ID | 必须证明的行为 |
|---|---|
| M01 | 同一显示文字BlockDefinition/BlockExecutor，对明确的StickS3目标和MockEInk目标分别执行，底层模拟设备实际内容改变；不能仅检查UI成功字符串 |
| M02 | StickS3Adapter调用既有协议Session；MockEInkAdapter使用独立MockEInkDevice。新增后者不修改StickS3固件、BLE Transport、旧Session/Protocol/MockTransport实现 |
| M03 | MockEInk仅具备显示文字能力；UI不创建运动/按键/Ping/原始指令/清屏等不支持控件；通过实际UI遍历验证，不仅检查首屏 |
| M04 | 不支持的能力、未知设备、未连接目标、非法参数必须明确失败，且不能改变显示或启动采集 |
| M05 | 至少两个同型号不同ID设备及一个EInk可独立维护状态；相同generation/seq不使事件混淆，来源保留ID及模拟标记；断开或切换一台不影响另一台 |
| M06 | StickS3 ASCII 1…160 bytes及颜色限制保持；EInk支持UTF-8、黑白及不同显示/刷新限制；非法颜色/编码/超限不会执行 |
| M07 | MockEInk刷新完成前不返回成功；刷新失败需传播；断开重连后迟到完成不污染新状态；等待/取消不可虚假成功 |
| M08 | UI发送使用发起时选中设备，切换目标后无旧成功状态/按键/采样串入；界面持续展示目标名与模拟来源 |
| M09 | Block定义包含唯一ID、名称/描述/分类、Trigger/Condition/Action/Data类型、输入输出、能力要求、执行位置、限制和结果/错误；执行器不按具体型号分支 |
| M10 | 原22项Swift核心测试、原2项UI测试、固件主机协议验证继续通过；旧协议固定样本、固件源、真实BLE源指纹不变；对修改后App运行iOS构建 |

真机回归：修改后的App应再次执行H01–H03（扫描/握手/文字/清屏/按键/IMU/Ping、断开重连、至少60秒采集同时指令），并补充目标切换行为。没有重新安装和现场观察时必须写 NOT RUN，不能沿用旧固件已通过结论来宣称新App通过。MockEInk永远不作为真实电子墨水屏兼容证明。

不在本阶段实现：完整积木编辑器/When–If–Do运行器、脚本运行、真实墨水屏驱动、Camera/Audio空壳、Wi-Fi/MQTT、云端、多个真实BLE连接性能保证、固件或分区修改。
