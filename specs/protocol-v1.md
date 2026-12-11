# Pocket Lab protocol v1（冻结）

手机为 Central，用户明确选择 StickS3 外设。所有字节流双向遵守此契约。

## GATT 与 Ready

- Service：B58A1000-6D9F-4D42-8F25-2A89B76C1000
- RX（手机写）：B58A1001-6D9F-4D42-8F25-2A89B76C1000，write with response
- TX（设备通知）：B58A1002-6D9F-4D42-8F25-2A89B76C1000，notify，CCCD
- 名称 Pocket Lab StickS3；名称不作为身份认证。订阅确认后发 device.info；protocol=1 且含最低能力才 Ready。无配对/加密认证，只限受控实验环境，不传敏感信息。

## 帧与资源边界

每帧是 2-byte unsigned big-endian JSON 字节长度 + UTF-8 JSON。长度 1…1024；总帧最多 1026 bytes；一条逻辑消息可跨任意多个 ATT 包；一个 ATT 包可含多个帧。两字节头也可能被分开。长度非法、缓冲超限、UTF-8/JSON/消息格式无效、版本不支持或半帧首字节后 2 秒未完成，显式报告错误、清空重组及关闭会话；重新连接不沿用半帧。

手机按 maximumWriteValueLength(for: .withResponse) 顺序分片，每片等 didWriteValueFor。固件按 min(peer MTU - 3, 180) 顺序通知，禁止帧交错；从完整帧队列输出，最多 8 帧；拥塞可丢完整传感器事件并计数，不能丢半帧。写入/通知失败断开会话。设备保持单 Central。

JSON 对象键顺序不影响语义。固定 fixtures 的 frame_hex/二进制文件是不可更新的共同输入；不得以重新编码后键顺序不同误判失败。所有类型有 v=1。请求 id 为 1…64 ASCII 字节，同一会话唯一，不能跨断线重放。

## 消息

request: {v:1,type:"request",id:"r1",command:"display.text",payload:{text:"Hello",color:"white"}}
response: {v:1,type:"response",id:"r1",ok:true,payload:{}}
错误 response: {v:1,type:"response",id:"r1",ok:false,error:{code:"invalid_payload",message:"..."},payload:{}}
event: {v:1,type:"event",event:"imu.sample",seq:42,device_ms:1234,payload:{ax:0.02,ay:0.01,az:1.0,unit:"g",stream:"r3"}}

响应必须按 id 精确匹配；重复、未知和已取消/过期响应只记日志。每请求 3 秒超时且支持取消；最多 8 个排队/在途请求，串行执行。任何断线失败全部在途/排队指令，停止实验，不自动恢复采集。设备不重放响应/业务。

## 指令与能力

- device.info {} → {protocol:1,model:"StickS3",firmware:"pocketlab-0.1.0",capabilities:[...],max_message:1024,imu_available:true,display_width:240,display_height:135}。capabilities 是支持的 command 及 event 名称数组。最低能力 device.info、ping、display.text、display.clear、button.pressed；IMU 仅真实初始化成功时宣传。
- ping {} → {device_ms:...}，手机测自身往返时间，不能把设备 uptime 与手机时钟直接相减。
- display.text {text:"Hello",color:"white"}：1…160 个可打印 ASCII 字节（可含换行）；颜色 white/red/green/blue/yellow；黑底，横屏 240×135，从左上角换行显示。不保证中文字体；非 ASCII 返回 invalid_payload。
- display.clear {}：黑屏，执行后回包。
- display.pixel {x:0,y:0,color:"white"}；display.line {x:0,y:0,x2:20,y2:20,color:"blue"}；display.rect {x:0,y:0,width:20,height:10,color:"green",filled:true}。坐标必须落在屏幕范围，矩形不能越界。
- display.brightness {value:128}，整数 0…255。
- imu.start {hz:10}：整数 1…20，返回 {hz:10,stream:"<本次 request id>"}；仅有新硬件样本时发事件；目标默认 10Hz。重复 start 建立新 stream。
- imu.stop {}：停止并移除尚未发送的旧 IMU 事件，然后回复；接收端停采集后忽略任何旧 stream 事件。
- device.memory {} → {heap_free:...,heap_min:...,psram_free:...,tx_dropped:...}。这些是设备本次实际测量，不是静态构建余量。模拟设备不宣称真实内存数据。
- button.pressed：{button:"A"} 或 {button:"B"}，带 seq 与 device_ms。seq 为该类事件在连接内单调递增 uint32，可用于发现缺失。
- imu.sample：三轴 g、stream、序号和 device_ms；手机同时记录本机接收时间，120 点滑窗并显示实际接收频率、序号缺口。

错误码：unsupported_command / invalid_payload / imu_unavailable / busy / internal。无合法 id 的坏帧不能生成可靠 response，关闭连接并记录协议错误。

## 连接与扩展

Idle → Scanning → Connecting → Discovering → device.info 握手 → Ready。扫描 10s，连接/发现各 10s，握手 3s。意外断开仅前台、当前选择设备，1/2/4s 最多三次重连；每次重新发现、订阅、握手。主动断开/取消/失去权限/蓝牙关闭/进入后台取消重试。旧 generation 回调与旧数据不能污染新连接。

新增能力使用明确 command 名称并加入 capabilities；不预装独立玩法，不引入动态脚本/规则引擎。v1 JSON 优先可读，后续二进制协议应使用新版本协商，不静默改变格式。
