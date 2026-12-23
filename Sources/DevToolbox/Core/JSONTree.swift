import Foundation

/// 树视图里定位一个节点用的路径段。
///
/// 不在内部用字符串路径，是因为键名本身可能含 `.` 或 `[]`，
/// 字符串往返会歧义。这里一律用段数组，只在展示/复制时转成字符串。
enum JSONPathSegment: Hashable {
    case key(String)
    case index(Int)

    /// 生成 `root` / `root[0]` / `root.user.name` / `root["a.b"]` 形式的路径。
    static func string(from segments: [JSONPathSegment]) -> String {
        var result = "root"
        for segment in segments {
            switch segment {
            case let .index(index):
                result += "[\(index)]"
            case let .key(key):
                if isBareKey(key) {
                    result += ".\(key)"
                } else {
                    let escaped = key
                        .replacingOccurrences(of: "\\", with: "\\\\")
                        .replacingOccurrences(of: "\"", with: "\\\"")
                    result += "[\"\(escaped)\"]"
                }
            }
        }
        return result
    }

    /// 只含字母数字下划线、且不以数字开头的键可以省掉引号。
    private static func isBareKey(_ key: String) -> Bool {
        guard let first = key.first, first.isLetter || first == "_" else { return false }
        return key.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }
}

/// 树视图的一个可见行。容器的开始和结束各占一行，行号连续。
struct JSONTreeRow: Identifiable {
    enum Role: Equatable {
        case value      // 标量行："key": 123
        case container  // 容器开始行："key": [
        case closing    // 容器结束行：]
    }

    let id: String
    let lineNumber: Int
    let depth: Int
    let role: Role
    /// 对象成员键名。数组元素为 nil。
    let key: String?
    /// 数组下标。对象成员为 nil。
    let index: Int?
    let path: String
    let segments: [JSONPathSegment]
    let kind: JSONValue.Kind
    /// 标量的展示文本（字符串已加引号转义）。
    let preview: String?
    /// 容器的子项数。
    let childCount: Int?
    let isExpanded: Bool
    let isLastChild: Bool

    /// 根节点不可删除——删掉它就什么都不剩了。
    var canDelete: Bool { !segments.isEmpty }
    /// 空容器没有可折叠的内容，不显示箭头。
    var canCollapse: Bool { role == .container && (childCount ?? 0) > 0 }
}

enum JSONTreeBuilder {
    /// 展开行数上限。几 MB 的 JSON 全展开会把主线程卡住，
    /// 超过这个数量后停止追加，至少保证界面还能用。
    static let rowLimit = 20_000

    /// 生成可见行。`collapsed` 存被折叠的容器路径，空集合表示全部展开。
    static func rows(root: JSONValue, collapsed: Set<String>) -> [JSONTreeRow] {
        var rows: [JSONTreeRow] = []
        var line = 1
        append(
            value: root,
            key: nil,
            index: nil,
            segments: [],
            depth: 0,
            isLastChild: true,
            collapsed: collapsed,
            rows: &rows,
            line: &line
        )
        return rows
    }

    /// 收集所有容器路径，供「全部折叠」使用。
    static func containerPaths(root: JSONValue) -> Set<String> {
        var result = Set<String>()
        collectContainers(value: root, segments: [], into: &result)
        return result
    }

    /// 标量的单行预览。字符串走 `JSONValue.quote`，与正式输出同一套转义。
    static func scalarPreview(_ value: JSONValue) -> String {
        switch value {
        case let .string(text): return JSONValue.quote(text)
        case let .number(text): return text
        case let .bool(flag): return flag ? "true" : "false"
        case .null: return "null"
        case .object, .array: return ""
        }
    }

    private static func append(
        value: JSONValue,
        key: String?,
        index: Int?,
        segments: [JSONPathSegment],
        depth: Int,
        isLastChild: Bool,
        collapsed: Set<String>,
        rows: inout [JSONTreeRow],
        line: inout Int
    ) {
        guard rows.count < rowLimit else { return }
        let path = JSONPathSegment.string(from: segments)

        switch value {
        case let .object(members):
            let isExpanded = members.isEmpty || !collapsed.contains(path)
            emit(
                rows: &rows, line: &line,
                id: path, depth: depth, role: .container,
                key: key, index: index, path: path, segments: segments,
                kind: .object, preview: nil, childCount: members.count,
                isExpanded: isExpanded, isLastChild: isLastChild
            )
            guard isExpanded, !members.isEmpty else { return }

            for (offset, member) in members.enumerated() {
                append(
                    value: member.value,
                    key: member.key,
                    index: nil,
                    segments: segments + [.key(member.key)],
                    depth: depth + 1,
                    isLastChild: offset == members.count - 1,
                    collapsed: collapsed,
                    rows: &rows,
                    line: &line
                )
            }
            emit(
                rows: &rows, line: &line,
                id: path + "#close", depth: depth, role: .closing,
                key: nil, index: nil, path: path, segments: segments,
                kind: .object, preview: nil, childCount: nil,
                isExpanded: true, isLastChild: isLastChild
            )

        case let .array(items):
            let isExpanded = items.isEmpty || !collapsed.contains(path)
            emit(
                rows: &rows, line: &line,
                id: path, depth: depth, role: .container,
                key: key, index: index, path: path, segments: segments,
                kind: .array, preview: nil, childCount: items.count,
                isExpanded: isExpanded, isLastChild: isLastChild
            )
            guard isExpanded, !items.isEmpty else { return }

            for (offset, item) in items.enumerated() {
                append(
                    value: item,
                    key: nil,
                    index: offset,
                    segments: segments + [.index(offset)],
                    depth: depth + 1,
                    isLastChild: offset == items.count - 1,
                    collapsed: collapsed,
                    rows: &rows,
                    line: &line
                )
            }
            emit(
                rows: &rows, line: &line,
                id: path + "#close", depth: depth, role: .closing,
                key: nil, index: nil, path: path, segments: segments,
                kind: .array, preview: nil, childCount: nil,
                isExpanded: true, isLastChild: isLastChild
            )

        default:
            emit(
                rows: &rows, line: &line,
                id: path, depth: depth, role: .value,
                key: key, index: index, path: path, segments: segments,
                kind: value.kind, preview: scalarPreview(value), childCount: nil,
                isExpanded: false, isLastChild: isLastChild
            )
        }
    }

    private static func emit(
        rows: inout [JSONTreeRow],
        line: inout Int,
        id: String,
        depth: Int,
        role: JSONTreeRow.Role,
        key: String?,
        index: Int?,
        path: String,
        segments: [JSONPathSegment],
        kind: JSONValue.Kind,
        preview: String?,
        childCount: Int?,
        isExpanded: Bool,
        isLastChild: Bool
    ) {
        guard rows.count < rowLimit else { return }
        rows.append(
            JSONTreeRow(
                id: id,
                lineNumber: line,
                depth: depth,
                role: role,
                key: key,
                index: index,
                path: path,
                segments: segments,
                kind: kind,
                preview: preview,
                childCount: childCount,
                isExpanded: isExpanded,
                isLastChild: isLastChild
            )
        )
        line += 1
    }

    private static func collectContainers(
        value: JSONValue,
        segments: [JSONPathSegment],
        into result: inout Set<String>
    ) {
        let path = JSONPathSegment.string(from: segments)
        switch value {
        case let .object(members):
            result.insert(path)
            for member in members {
                collectContainers(
                    value: member.value,
                    segments: segments + [.key(member.key)],
                    into: &result
                )
            }
        case let .array(items):
            result.insert(path)
            for (offset, item) in items.enumerated() {
                collectContainers(
                    value: item,
                    segments: segments + [.index(offset)],
                    into: &result
                )
            }
        default:
            break
        }
    }
}

extension JSONValue {
    /// 按路径取子节点。空路径返回自身。
    func value(at segments: [JSONPathSegment]) -> JSONValue? {
        guard let first = segments.first else { return self }
        let rest = Array(segments.dropFirst())
        switch (self, first) {
        case let (.object(members), .key(key)):
            guard let member = members.first(where: { $0.key == key }) else { return nil }
            return member.value.value(at: rest)
        case let (.array(items), .index(index)):
            guard items.indices.contains(index) else { return nil }
            return items[index].value(at: rest)
        default:
            return nil
        }
    }

    /// 返回删除了指定路径节点后的副本。根节点不可删，路径无效返回 nil。
    func removing(at segments: [JSONPathSegment]) -> JSONValue? {
        guard let first = segments.first else { return nil }
        let rest = Array(segments.dropFirst())
        switch (self, first) {
        case let (.object(members), .key(key)):
            guard let offset = members.firstIndex(where: { $0.key == key }) else { return nil }
            var copy = members
            if rest.isEmpty {
                copy.remove(at: offset)
                return .object(copy)
            }
            guard let child = members[offset].value.removing(at: rest) else { return nil }
            copy[offset] = JSONValue.JSONMember(key: key, value: child)
            return .object(copy)

        case let (.array(items), .index(index)):
            guard items.indices.contains(index) else { return nil }
            var copy = items
            if rest.isEmpty {
                copy.remove(at: index)
                return .array(copy)
            }
            guard let child = items[index].removing(at: rest) else { return nil }
            copy[index] = child
            return .array(copy)

        default:
            return nil
        }
    }
}
