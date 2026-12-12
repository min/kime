/// A declarative cell with a typed content update. Store child nodes before calling super.
/// The initial model and subsequent reconfigurations may call `update(with:)` on any thread.
open class ModelCellNode<Model: Sendable>: LayoutCellNode {
    /// The latest typed model, including during the initial update.
    nonisolated public var model: Model? {
        nodeModel as? Model
    }

    nonisolated public init(model: Model) {
        super.init()
        nodeModel = model
        update(with: model)
    }

    /// Override to update stored children. Invalidate any model-dependent layout here.
    nonisolated open func update(with model: Model) {}

    /// Reuse eligibility is separate from applying content to the cell.
    nonisolated public final override func canUpdate(nodeModel: any Sendable) -> Bool {
        nodeModel is Model
    }

    nonisolated final override func applyReconfiguration(_ value: any Sendable) {
        guard let model = value as? Model else { return }
        nodeModel = model
        update(with: model)
        setNeedsLayout()
    }
}
