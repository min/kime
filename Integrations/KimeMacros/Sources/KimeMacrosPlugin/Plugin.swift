import KimeMacrosImplementation
import SwiftCompilerPlugin
import SwiftSyntax
import SwiftSyntaxMacros

// The compiler finds macro types by module-qualified name, so the plug-in module declares its own
// types and forwards to the implementation (which lives in a library target to be testable on the
// simulator).

/// `@NodeLayout`.
public enum NodeLayoutMacro: MemberMacro, MemberAttributeMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        try KimeMacrosImplementation.NodeLayoutMacro.expansion(
            of: node,
            providingMembersOf: declaration,
            conformingTo: protocols,
            in: context
        )
    }

    public static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingAttributesFor member: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [AttributeSyntax] {
        try KimeMacrosImplementation.NodeLayoutMacro.expansion(
            of: node,
            attachedTo: declaration,
            providingAttributesFor: member,
            in: context
        )
    }
}

/// `@_NodeLayoutManagesSubnodes`.
public enum ManagesSubnodesMacro: BodyMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingBodyFor declaration: some DeclSyntaxProtocol & WithOptionalCodeBlockSyntax,
        in context: some MacroExpansionContext
    ) throws -> [CodeBlockItemSyntax] {
        try KimeMacrosImplementation.ManagesSubnodesMacro.expansion(
            of: node,
            providingBodyFor: declaration,
            in: context
        )
    }
}

@main struct KimeMacrosPlugin: CompilerPlugin {
    let providingMacros: [any Macro.Type] = [
        NodeLayoutMacro.self,
        ManagesSubnodesMacro.self,
    ]
}
