# Pocket Lab 图标与 Logo

设计主题是“把硬件能力装进口袋”：米白色口袋容纳一块荧光绿积木，钴蓝底保持鲜明辨识度。形象不绑定某个设备型号；不使用细小电路、文字缩写或硬件照片，重点检查缩小后的轮廓。

## 最终素材

| 文件 | 用途 |
|---|---|
| [pocketlab-icon-master.png](pocketlab-icon-master.png) | 1254×1254 的生成母图，蓝底图形标记，可独立使用 |
| [AppIcon-1024.png](../../ios/PocketLab/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png) | App实际使用的1024×1024、RGB、无alpha PNG；由母图用macOS sips等比缩小导出 |
| [pocketlab-logo-horizontal.png](pocketlab-logo-horizontal.png) | 2172×724 的蓝底横版Logo，配准确的 Pocket Lab 字标，供项目页面和介绍使用 |
| [prompts.md](prompts.md) | 内置imagegen的最终生成提示词与参考关系 |
| [assets.sha256](assets.sha256) | 最终三个图形文件的SHA-256，相对仓库根目录核验 |

最终素材是PNG；母图和横版Logo均有蓝色背景。透明版尝试出现杂边，没有纳入正式交付，也没有放进App。用户可直接使用这里的蓝底完整标识，不应把失败预览当作正式透明Logo。

## 接入和验证

App使用 `Assets.xcassets/AppIcon.appiconset`，由 `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon` 选择，并加入App资源阶段。源图保留完整方形，由系统处理图标展示形状；未手工修改Info.plist。Apple支持通过Xcode的asset catalog加入图标，详见[官方添加App图标说明](https://developer.apple.com/help/app-store-connect/manage-app-information/add-an-app-icon/)。

接入前固定的图片基准为1024×1024、RGB、无alpha，SHA-256为 `017c32d5a3984845e28948eab89fb117c5bbc86ad40d2c7224a2fe6e76bd3815`。验收为模拟器/真机构建通过、包内存在Assets.car和CFBundleIcons→AppIcon、系统生成小图可辨、原冻结指纹不变。

实际结果：两种构建均exit0，真机严格签名校验exit0，App与iPad图标条目均生成；已查看120px系统导出图，无意外裁切。构建号从2升为3，版本保持0.2.0；build3已安装到原iPhone，安装exit0。

安装后通过 `devicectl device info appIcon` 从iPhone回读180px图标，`allow-placeholder=false`，exit0；已查看并确认系统圆角显示的口袋/积木图形正确。此结果证明图标资源已在真机安装生效，不等于App启动或真实BLE验收。可公开资源摘要见 [app-icon-validation.json](../evidence/app-icon-validation.json)。

本次只新增图形资源、资源接线和构建号；没有改Swift功能代码、测试、协议或固件。原冻结指纹全部一致。之前51项核心/10项UI结果仍是上一轮功能验证，本次没有重复执行整套功能测试，也不据图标安装宣称真实BLE验收通过。

设计检查应用ui-design的UI-020：在实际小尺寸分别核验形状辨识与产品含义；主屏名称仍由系统显示Pocket Lab。这里是设计与资源检查，没有进行用户研究或声明完整可访问性验收。
