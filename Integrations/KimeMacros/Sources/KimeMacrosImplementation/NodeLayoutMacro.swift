import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// A diagnostic of the Kime macros.
public struct KimeMacroDiagnostic: DiagnosticMessage, Error {
    public let message: String
    public let diagnosticID: MessageID
    public let severity: DiagnosticSeverity

    init(_ id: String, _ message: String, severity: DiagnosticSeverity = .error) {
        self.message = message
        diagnosticID = MessageID(domain: "KimeMacros", id: id)
        self.severity = severity
    }

    static let notAClass = KimeMacroDiagnostic(
        "notAClass", "@NodeLayout applies to a class that inherits from Node (or a subclass such as CellNode)"
    )
    static let noBody = KimeMacroDiagnostic(
        "noBody",
        "@NodeLayout needs 'var body: LayoutBody { … }' or 'func body(_ sizeRange: SizeRange) -> LayoutBody { … }'"
    )
    static let ownLayout = KimeMacroDiagnostic(
        "ownLayout", "@NodeLayout generates layout(sizeRange:) from 'body'; remove this declaration"
    )
    static let bodyWithoutGetter = KimeMacroDiagnostic(
        "bodyWithoutGetter", "'body' must be a computed property with a getter"
    )
}

/// The `body` a `@NodeLayout` class declares.
enum LayoutBodyDeclaration {
    /// `var body` with its getter's statements.
    case property(isNonisolated: Bool, statements: CodeBlockItemListSyntax)
    /// `func body(_ name: SizeRange)` with the parameter's internal name and the statements.
    case function(isNonisolated: Bool, label: String?, parameterName: String, statements: CodeBlockItemListSyntax)

    static func find(in members: MemberBlockItemListSyntax) throws -> (LayoutBodyDeclaration, Syntax)? {
        for member in members {
            if let variable = member.decl.as(VariableDeclSyntax.self),
               let binding = variable.bindings.first,
               binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "body" {
                guard let statements = getterStatements(of: binding) else {
                    throw DiagnosticsError(diagnostics: [Diagnostic(
                        node: variable,
                        message: KimeMacroDiagnostic.bodyWithoutGetter
                    )])
                }
                return (
                    .property(isNonisolated: variable.modifiers.isNonisolated, statements: statements),
                    Syntax(variable)
                )
            }
            if let function = member.decl.as(FunctionDeclSyntax.self), function.name.text == "body",
               function.signature.parameterClause.parameters.count == 1,
               let parameter = function.signature.parameterClause.parameters.first,
               let statements = function.body?.statements {
                let label = parameter.firstName.tokenKind == .wildcard ? nil : parameter.firstName.text
                let name = (parameter.secondName ?? parameter.firstName).text
                return (
                    .function(
                        isNonisolated: function.modifiers.isNonisolated,
                        label: label,
                        parameterName: name,
                        statements: statements
                    ),
                    Syntax(function)
                )
            }
        }
        return nil
    }

    private static func getterStatements(of binding: PatternBindingSyntax) -> CodeBlockItemListSyntax? {
        switch binding.accessorBlock?.accessors {
        case .getter(let statements):
            statements
        case .accessors(let accessors):
            accessors.first { $0.accessorSpecifier.tokenKind == .keyword(.get) }?.body?.statements
        case nil:
            nil
        }
    }
}

extension DeclModifierListSyntax {
    var isNonisolated: Bool {
        contains { $0.name.tokenKind == .keyword(.nonisolated) }
    }

    /// The access modifier for a member that overrides an `open` method in this class.
    var overrideAccess: String {
        if contains(where: { $0.name.tokenKind == .keyword(.open) }) {
            return "open "
        }
        if contains(where: { $0.name.tokenKind == .keyword(.public) }) {
            return "public "
        }
        if contains(where: { $0.name.tokenKind == .keyword(.package) }) {
            return "package "
        }
        return ""
    }

    /// The access modifier for an initialiser of this class.
    var initAccess: String {
        if contains(where: { $0.name.tokenKind == .keyword(.open) || $0.name.tokenKind == .keyword(.public) }) {
            return "public "
        }
        if contains(where: { $0.name.tokenKind == .keyword(.package) }) {
            return "package "
        }
        return ""
    }
}

extension AttributeListSyntax {
    func contains(named name: String) -> Bool {
        contains { element in
            guard case .attribute(let attribute) = element else { return false }
            return attribute.attributeName.trimmedDescription == name
                || attribute.attributeName.trimmedDescription.hasSuffix(".\(name)")
        }
    }
}

public enum NodeLayoutMacro: MemberMacro, MemberAttributeMacro {
    // MARK: Member

    public static func expansion(
        of node: AttributeSyntax,
        providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let classDecl = declaration.as(ClassDeclSyntax.self), classDecl.inheritanceClause != nil else {
            throw DiagnosticsError(diagnostics: [Diagnostic(node: node, message: KimeMacroDiagnostic.notAClass)])
        }
        let members = classDecl.memberBlock.members
        for member in members {
            if let function = member.decl.as(FunctionDeclSyntax.self),
               function.name.text == "layout",
               function.signature.parameterClause.parameters.count == 1,
               function.signature.parameterClause.parameters.first?.firstName.text == "sizeRange" {
                throw DiagnosticsError(diagnostics: [Diagnostic(
                    node: function,
                    message: KimeMacroDiagnostic.ownLayout
                )])
            }
        }
        guard let (body, _) = try LayoutBodyDeclaration.find(in: members) else {
            throw DiagnosticsError(diagnostics: [Diagnostic(node: node, message: KimeMacroDiagnostic.noBody)])
        }

        let access = classDecl.modifiers.overrideAccess
        var result: [DeclSyntax] = []
        let layoutExpression: String
        switch body {
        case .property(true, _):
            layoutExpression = "body"
        case .function(true, let label, _, _):
            layoutExpression = "body(\(label.map { "\($0): " } ?? "")sizeRange)"
        case .property(false, let statements):
            result.append(nodeLayoutBodyCopy(parameterName: "sizeRange", statements: statements))
            layoutExpression = "_nodeLayoutBody(sizeRange)"
        case .function(false, _, let parameterName, let statements):
            result.append(nodeLayoutBodyCopy(parameterName: parameterName, statements: statements))
            layoutExpression = "_nodeLayoutBody(sizeRange)"
        }
        result.append("""
        \(raw: access)nonisolated override func layout(sizeRange: SizeRange) \
        -> (any LayoutContainer)? {
            LayoutBuilder.container(body: \(raw: layoutExpression))
        }
        """)

        let declaresInit = members.contains { $0.decl.is(InitializerDeclSyntax.self) }
        if !declaresInit {
            result.append("""
            \(raw: classDecl.modifiers.initAccess)nonisolated override init() {
                super.init()
                self.managesSubnodes = true
            }
            """)
        }
        return result
    }

    /// A nonisolated copy of a `body` that is isolated to the main actor (as every member of a
    /// node subclass is by default), callable from `layout(sizeRange:)`.
    private static func nodeLayoutBodyCopy(parameterName: String, statements: CodeBlockItemListSyntax) -> DeclSyntax {
        let parameter = parameterName == "sizeRange" ? "_ sizeRange" : "_ \(parameterName)"
        return """
        @LayoutBuilder
        nonisolated private func _nodeLayoutBody(\(raw: parameter): SizeRange) -> LayoutBody {
            \(statements.trimmed)
        }
        """
    }

    // MARK: Member attributes

    public static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingAttributesFor member: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [AttributeSyntax] {
        guard declaration.is(ClassDeclSyntax.self) else { return [] }
        if let variable = member.as(VariableDeclSyntax.self),
           variable.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "body",
           !variable.attributes.contains(named: "LayoutBuilder") {
            return ["@LayoutBuilder"]
        }
        if let function = member.as(FunctionDeclSyntax.self), function.name.text == "body",
           !function.attributes.contains(named: "LayoutBuilder") {
            return ["@LayoutBuilder"]
        }
        if let initializer = member.as(InitializerDeclSyntax.self), initializer.body != nil,
           !initializer.modifiers.contains(where: { $0.name.tokenKind == .keyword(.convenience) }),
           !initializer.attributes.contains(named: "_NodeLayoutManagesSubnodes") {
            return ["@_NodeLayoutManagesSubnodes"]
        }
        return []
    }
}

/// Sets `managesSubnodes` right after `super.init(…)` in an initialiser. An
/// initialiser that delegates to `self.init(…)` is left alone (the delegated one sets it); one
/// that relies on the implicit `super.init()` at its end gets it spelled out.
public enum ManagesSubnodesMacro: BodyMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingBodyFor declaration: some DeclSyntaxProtocol & WithOptionalCodeBlockSyntax,
        in context: some MacroExpansionContext
    ) throws -> [CodeBlockItemSyntax] {
        guard let statements = declaration.body?.statements else { return [] }
        let setter: CodeBlockItemSyntax = "self.managesSubnodes = true"
        var result = Array(statements)
        if let index = result.firstIndex(where: { callsInit(on: "super", $0) }) {
            result.insert(setter, at: index + 1)
        } else if result.contains(where: { callsInit(on: "self", $0) }) {
            return result
        } else {
            result.append("super.init()")
            result.append(setter)
        }
        return result
    }

    /// Whether `item` is a (possibly `try`/`await`) call of `receiver.init(…)`.
    private static func callsInit(on receiver: String, _ item: CodeBlockItemSyntax) -> Bool {
        guard case .expr(var expression) = item.item else { return false }
        while true {
            if let tryExpression = expression.as(TryExprSyntax.self) {
                expression = tryExpression.expression
            } else if let awaitExpression = expression.as(AwaitExprSyntax.self) {
                expression = awaitExpression.expression
            } else {
                break
            }
        }
        guard let call = expression.as(FunctionCallExprSyntax.self),
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.tokenKind == .keyword(.`init`) else { return false }
        return member.base?.trimmedDescription == receiver
    }
}
