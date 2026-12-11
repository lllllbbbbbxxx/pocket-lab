# 文件变更清单

本轮所有开发文件均新建于 PocketLab/；没有修改原鼠标项目源码、配置、测试、脚本或已有固件产物。没有Git仓库，故commit为N/A；以基线与交付SHA-256作为可复核指纹。

本清单不列依赖缓存、DerivedData、构建中间产物和每次XCTest的内部bundle；实际命令日志、截图与阶段记录保留在 docs/evidence/。

## 新增源码与文档

- `.gitignore`
- `README.md`
- `docs/architecture.md`
- `docs/code-reading-guide.md`
- `docs/firmware-install.md`
- `docs/hardware-acceptance.md`
- `docs/iphone-install.md`
- `docs/test-results.md`
- `firmware/sticks3/.host-build/protocol-test`
- `firmware/sticks3/.host-build/protocol-test.dSYM/Contents/Info.plist`
- `firmware/sticks3/.host-build/protocol-test.dSYM/Contents/Resources/DWARF/protocol-test`
- `firmware/sticks3/.host-build/protocol-test.dSYM/Contents/Resources/Relocations/aarch64/protocol-test.yml`
- `firmware/sticks3/include/LabProtocol.h`
- `firmware/sticks3/platformio.ini`
- `firmware/sticks3/src/LabProtocol.cpp`
- `firmware/sticks3/src/main.cpp`
- `firmware/sticks3/test/protocol_test.cpp`
- `ios/PocketLab/ConsoleView.swift`
- `ios/PocketLab/CoreBluetoothTransport.swift`
- `ios/PocketLab/DeviceView.swift`
- `ios/PocketLab/ExperimentsView.swift`
- `ios/PocketLab/Info.plist`
- `ios/PocketLab/LabAppModel.swift`
- `ios/PocketLab/PocketLabApp.swift`
- `ios/PocketLab.xcodeproj/project.pbxproj`
- `ios/PocketLab.xcodeproj/xcshareddata/xcschemes/PocketLab.xcscheme`
- `ios/PocketLabUITests/PocketLabUITests.swift`
- `ios/README.md`
- `packages/LabCore/Package.swift`
- `packages/LabCore/Sources/LabCore/DeviceSession.swift`
- `packages/LabCore/Sources/LabCore/MockTransport.swift`
- `packages/LabCore/Sources/LabCore/Models.swift`
- `packages/LabCore/Sources/LabCore/Protocol.swift`
- `packages/LabCore/Sources/LabCore/Transport.swift`
- `packages/LabCore/Tests/LabCoreTests/ProtocolTests.swift`
- `packages/LabCore/Tests/LabCoreTests/SessionTests.swift`
- `scripts/firmware-build`
- `scripts/firmware-inspect-backup`
- `scripts/firmware-test`
- `scripts/verify-fingerprints.py`
- `specs/FROZEN.sha256`
- `specs/acceptance-v1.md`
- `specs/fixtures/README.md`
- `specs/fixtures/button.bin`
- `specs/fixtures/error.bin`
- `specs/fixtures/hello.bin`
- `specs/fixtures/imu.bin`
- `specs/fixtures/info.bin`
- `specs/fixtures/ok.bin`
- `specs/fixtures/utf8.bin`
- `specs/fixtures/v1.json`
- `specs/implementation-notes-v1.md`
- `specs/protocol-v1.md`

## 主要可运行产物

- `ios/PocketLab.xcodeproj`：Xcode打开，模拟器直接运行；真机须用户签名。
- `ios/.derivedData/Build/Products/Debug-iphonesimulator/PocketLab.app`：本次模拟器构建。
- `ios/.deviceDerivedData/Build/Products/Debug-iphoneos/PocketLab.app`：本次无签名iPhoneOS构建，不能直接当作已安装真机。
- `firmware/sticks3/.pio/build/pocketlab-sticks3/firmware.bin`：已编译、未烧录的固件。
