import Foundation

// MARK: - Which steps are live

/// Works out which steps a run or an export uses: switched-off ones are left out, and a
/// group's steps take the group's place.
///
/// Read from what the 261223 Editor saves and exports: `enabled: false` switches a step
/// off, a group holds its steps in `children`, and switching a Loop off also drops the
/// End Loop that closes it, so the steps between run once.
enum StoryFlowRunPlan {

    // MARK: Workflow steps

    /// The steps a run walks through, in order. A Selector stays one step, which the
    /// engine skips: running its options one after another would play them all.
    static func steps(for steps: [WorkflowStep]) -> [WorkflowStep] {
        live(flattened(steps))
    }

    /// Steps shown as Off in the list: switched off themselves, or tied to one that is.
    static func offStepIDs(in steps: [WorkflowStep]) -> Set<UUID> {
        var entries: [Entry<WorkflowStep>] = []
        var previousPromptIsOff = false
        for step in steps {
            entries.append(entry(for: step, followsOffPrompt: previousPromptIsOff))
            previousPromptIsOff = step.type == .promptInstruction && isOff(step)
        }
        return Set(markingLoopPartners(entries).filter(\.isOff).map(\.element.id))
    }

    static func isOff(_ step: WorkflowStep) -> Bool { step.sourceItem?.isOff ?? false }

    private static func flattened(_ steps: [WorkflowStep]) -> [Entry<WorkflowStep>] {
        var result: [Entry<WorkflowStep>] = []
        var previousPromptIsOff = false
        for step in steps {
            let current = entry(for: step, followsOffPrompt: previousPromptIsOff)
            previousPromptIsOff = step.type == .promptInstruction && current.isOff
            if let children = step.groupChildren {
                if !current.isOff {
                    result += flattened(StoryFlowProjectCodec.steps(from: children))
                }
            } else {
                result.append(current)
            }
        }
        return result
    }

    /// The Generate made for a prompt when a project is loaded goes off with that prompt.
    private static func entry(for step: WorkflowStep, followsOffPrompt: Bool) -> Entry<WorkflowStep> {
        let promptsOwnRender = step.type == .generate && step.sourceItem == nil
        return Entry(element: step,
                     isOff: isOff(step) || (promptsOwnRender && followsOffPrompt),
                     opensLoop: step.type == .loop,
                     closesLoop: step.type == .endLoop)
    }

    // MARK: Project items

    /// The items an export writes, with groups replaced by their contents.
    static func items(for items: [StoryFlowItem]) -> [StoryFlowItem] {
        func flattened(_ items: [StoryFlowItem]) -> [Entry<StoryFlowItem>] {
            items.flatMap { item -> [Entry<StoryFlowItem>] in
                if let children = item.groupChildren { return item.isOff ? [] : flattened(children) }
                return [Entry(element: item, isOff: item.isOff,
                              opensLoop: item.type == "loop", closesLoop: item.type == "loopEnd")]
            }
        }
        return live(flattened(items))
    }

    // MARK: Loops

    private struct Entry<Element> {
        let element: Element
        var isOff: Bool
        let opensLoop: Bool
        let closesLoop: Bool
    }

    private static func live<Element>(_ entries: [Entry<Element>]) -> [Element] {
        markingLoopPartners(entries).filter { !$0.isOff }.map(\.element)
    }

    private static func markingLoopPartners<Element>(_ entries: [Entry<Element>]) -> [Entry<Element>] {
        var result = entries
        var open: [Int] = []
        for index in entries.indices {
            if entries[index].opensLoop {
                open.append(index)
            } else if entries[index].closesLoop, let loop = open.popLast(), entries[loop].isOff {
                result[index].isOff = true
            }
        }
        return result
    }
}

// MARK: - Reading containers

extension StoryFlowItem {
    /// Switched off in the Editor ("Include item in export").
    var isOff: Bool { extra["enabled"] == .bool(false) }

    /// A group's steps, or nil if this isn't a group in a form that can be read.
    var groupChildren: [StoryFlowItem]? {
        type == "group" ? Self.items(in: extra["children"]) : nil
    }

    /// A Selector's options, or nil if this isn't a Selector in a form that can be read.
    var selectorOptions: [SelectorOption]? {
        guard type == "selector", case .array(let options)? = extra["options"] else { return nil }
        var result: [SelectorOption] = []
        for option in options {
            guard let item = StoryFlowItem(option) else { return nil }
            if let children = item.groupChildren {
                result.append(SelectorOption(name: item.extra["name"]?.stringValue ?? "", items: children, isOff: item.isOff))
            } else if item.type == "item", let type = item.extra["itemType"]?.stringValue {
                let step = StoryFlowItem(type: type, value: item.value, extra: item.extra)
                var name = ""
                if case .object(let meta)? = item.extra["meta"] {
                    name = meta["selectorOptionName"]?.stringValue ?? ""
                }
                result.append(SelectorOption(name: name, items: [step], isOff: item.isOff))
            } else {
                return nil
            }
        }
        return result
    }

    struct SelectorOption {
        let name: String
        let items: [StoryFlowItem]
        let isOff: Bool
    }

    private static func items(in value: StoryFlowItemValue?) -> [StoryFlowItem]? {
        guard case .array(let values)? = value else { return nil }
        let items = values.compactMap(StoryFlowItem.init)
        return items.count == values.count ? items : nil
    }

    private init?(_ value: StoryFlowItemValue) {
        guard case .object(var fields) = value, let type = fields.removeValue(forKey: "type")?.stringValue
        else { return nil }
        let value = fields.removeValue(forKey: "value")
        self.init(type: type, value: value ?? .null, extra: fields, omitsValue: value == nil)
    }
}

extension WorkflowStep {
    var groupChildren: [StoryFlowItem]? {
        type == .passthrough && parameters["itemType"] == "group" ? sourceItem?.groupChildren : nil
    }
}
