import Foundation

public enum DisplayTool: String, Codable, CaseIterable, Sendable {
    case pixel, line, rectangle, brightness

    public var blockID: BlockID {
        switch self {
        case .pixel: return .drawPixel
        case .line: return .drawLine
        case .rectangle: return .drawRectangle
        case .brightness: return .setBrightness
        }
    }

    public var title: String {
        switch self {
        case .pixel: return "画点"
        case .line: return "画线"
        case .rectangle: return "画矩形"
        case .brightness: return "设置亮度"
        }
    }

    var definition: BlockDefinition {
        let parameters: [(String, String)]
        let origin = [("x", "起点横坐标"), ("y", "起点纵坐标")]
        let color = [("color", "绘制颜色")]
        switch self {
        case .pixel: parameters = origin + color
        case .line: parameters = origin + [("x2", "终点横坐标"), ("y2", "终点纵坐标")] + color
        case .rectangle: parameters = origin + [("width", "宽度"), ("height", "高度"), ("filled", "填充内部")] + color
        case .brightness: parameters = [("value", "屏幕亮度")]
        }
        let fields = parameters.map { key, label in
            BlockField(name: key, type: key == "color" ? "DisplayColor" : key == "filled" ? "Bool" : "Int",
                       description: label, required: true)
        }
        return BlockDefinition(id: blockID, name: title, description: "在当前目标屏幕上" + title, category: "显示",
            kind: .action, input: fields, output: [.init(name: "confirmed", type: "Bool", description: "设备执行确认", required: true)],
            requiredCapabilities: [.display], executionLocations: [.app],
            constraints: [self == .brightness ? "整数 0…255" : "坐标从零开始，图形不能越界，颜色须受目标支持"],
            resultDescription: "设备确认后继续", errorDescriptions: ["目标不支持", "参数超出范围", "设备未确认"])
    }
}

public enum DisplayAction: Codable, Sendable {
    case pixel(x: Int, y: Int, color: DisplayColor)
    case line(x: Int, y: Int, x2: Int, y2: Int, color: DisplayColor)
    case rectangle(x: Int, y: Int, width: Int, height: Int, color: DisplayColor, filled: Bool)
    case brightness(Int)

    public var tool: DisplayTool {
        switch self {
        case .pixel: return .pixel
        case .line: return .line
        case .rectangle: return .rectangle
        case .brightness: return .brightness
        }
    }

    func validate(on display: DisplayCapability) throws {
        guard display.tools.contains(tool) else { throw DeviceArchitectureError.unsupportedOperation(tool.title) }
        func point(_ x: Int, _ y: Int, _ color: DisplayColor) throws {
            guard x >= 0, x < display.width, y >= 0, y < display.height, display.supportedColors.contains(color)
            else { throw DeviceArchitectureError.invalidParameter("坐标超出屏幕或颜色不受支持") }
        }
        switch self {
        case .pixel(let x, let y, let color): try point(x, y, color)
        case .line(let x, let y, let x2, let y2, let color):
            try point(x, y, color)
            try point(x2, y2, color)
        case .rectangle(let x, let y, let w, let h, let color, _):
            try point(x, y, color)
            guard w > 0, h > 0, w <= display.width - x, h <= display.height - y
            else { throw DeviceArchitectureError.invalidParameter("矩形尺寸无效或越界") }
        case .brightness(let value):
            guard (0...255).contains(value) else { throw DeviceArchitectureError.invalidParameter("亮度范围为 0…255") }
        }
    }
}
