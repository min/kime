/// The tables for the C-like and scripting families.
enum CLikeLanguages {
    private static let cKeywords = """
    auto break case const continue default do else enum extern for goto if inline register restrict return sizeof
    static struct switch typedef union volatile while _Alignas _Alignof _Atomic _Bool _Complex _Generic _Noreturn
    _Static_assert _Thread_local char double float int long short signed unsigned void bool
    """

    private static let jsKeywords = """
    break case catch const continue debugger default delete do else export finally for if import in instanceof let
    return super switch this throw try typeof var void while with yield async await of static from as
    """

    static let objcAtKeywords = WordTable([
        .keyword: """
        interface implementation end property synthesize dynamic protocol class selector encode autoreleasepool try
        catch finally throw optional required import public private protected package compatibility_alias available
        defs synchronized
        """,
    ])

    private static func lang(
        _ kw: String, fn: String = "", typeKw: String = "", consts: String = "", types: String = "", fns: String = "",
        ci: Bool = false, hash: CLikeLanguage.Hash = .none, sq: CLikeLanguage.SingleQuote = .string,
        bt: CLikeLanguage.Backtick = .none, interp: CLikeLanguage.Interpolation = .none,
        prefix: CLikeLanguage.StringPrefixes = .none, _ features: CLikeLanguage.Features = []
    ) -> CLikeLanguage {
        CLikeLanguage(
            words: WordTable(caseInsensitive: ci, [
                .keyword: kw, .functionKeyword: fn, .typeKeyword: typeKw,
                .constant: consts, .type: types, .function: fns,
            ]),
            hash: hash, singleQuote: sq, backtick: bt, interpolation: interp, stringPrefixes: prefix, features: features
        )
    }

    static let c = lang(
        cKeywords, typeKw: "struct union enum", consts: "NULL true false", types: "FILE",
        hash: .preprocessor, sq: .character, prefix: .c,
        [.noCapitalizedTypes, .noCapitalizedCallAsType, .underscoreTTypes, .arrowMembers]
    )

    static let objc = lang(
        cKeywords + """
         self super instancetype nonatomic atomic strong weak copy assign retain readonly readwrite nullable nonnull
        null_unspecified null_resettable getter setter in out inout bycopy byref oneway __block __weak __strong
        __unsafe_unretained __bridge __bridge_transfer __bridge_retained __kindof __autoreleasing _Nullable _Nonnull
        """,
        typeKw: "struct union enum", consts: "YES NO nil Nil NULL true false",
        types: "id SEL Class IMP BOOL NSInteger NSUInteger CGFloat FILE",
        hash: .preprocessor, sq: .character, prefix: .c,
        [.objcAt, .noCapitalizedCallAsType, .underscoreTTypes, .objcSelectors, .arrowMembers]
    )

    static let cpp = lang(
        cKeywords + """
         alignas alignof and and_eq asm catch char8_t char16_t char32_t class concept consteval constexpr constinit
        const_cast co_await co_return co_yield decltype delete dynamic_cast explicit export final friend mutable
        namespace noexcept not not_eq operator or or_eq override private protected public reinterpret_cast requires
        static_assert static_cast template this thread_local throw try typeid using virtual wchar_t xor xor_eq
        """,
        typeKw: "struct union enum class typename new", consts: "NULL true false nullptr",
        hash: .preprocessor, sq: .character, prefix: .cpp,
        [.noCapitalizedCallAsType, .underscoreTTypes, .doubleBracketAttributes, .quoteDigitSeparators, .arrowMembers]
    )

    static let csharp = lang(
        """
        abstract as base bool break byte case catch char checked const continue decimal default do sealed double else
        event explicit extern finally fixed float for foreach goto if implicit in int internal is lock long namespace
        object operator out override params private protected public readonly ref return sbyte short sizeof stackalloc
        static string switch this throw try typeof uint ulong unchecked unsafe ushort using virtual void volatile while
        async await dynamic global nameof notnull partial var when where with yield required scoped unmanaged init
        """,
        typeKw: "class struct interface enum record new delegate", consts: "true false null",
        hash: .preprocessor, sq: .character,
        [.tripleQuotes, .noTripleQuoteEscapes, .csharpStrings, .noCapitalizedCallAsType]
    )

    static let java = lang(
        """
        abstract assert boolean break byte case catch char const continue default do double else final finally float
        for goto if import instanceof int long native package private protected public return short static strictfp
        super switch synchronized this throw throws transient try void volatile while var sealed permits non yield
        """,
        typeKw: "class interface enum record extends implements new", consts: "true false null",
        sq: .character, [.atAttributes, .tripleQuotes, .dollarInIdentifiers]
    )

    static let kotlin = lang(
        """
        as break continue do else for if in is package return super this throw try typeof val var when while by catch
        constructor finally import init where actual abstract annotation companion const crossinline data enum expect
        external final infix inline inner internal lateinit noinline open operator out override private protected
        public reified sealed suspend tailrec vararg value it
        """,
        fn: "fun", typeKw: "class interface object typealias", consts: "true false null",
        sq: .character, bt: .identifier, interp: .kotlin,
        [.nestedComments, .atAttributes, .tripleQuotes, .noTripleQuoteEscapes]
    )

    static let swift = lang(
        """
        deinit fileprivate import init inout internal let open operator private precedencegroup public rethrows static
        subscript var break case catch continue default defer do else fallthrough for guard if in repeat return throw
        switch where while as is try throws async await some any self Self super final lazy mutating nonmutating
        override required convenience dynamic optional weak unowned indirect nonisolated isolated consuming borrowing
        sending package macro willSet didSet
        """,
        fn: "func", typeKw: "class struct enum protocol extension actor typealias associatedtype",
        consts: "true false nil", hash: .swift, sq: .none, bt: .identifier, interp: .swift,
        [.nestedComments, .atAttributes, .swiftDollar, .tripleQuotes, .noAllCapsConstants, .noLeadingDotNumbers]
    )

    static let go = lang(
        """
        break case chan const continue default defer else fallthrough for go goto if import interface map package range
        return select struct switch var
        """,
        fn: "func", typeKw: "type", consts: "true false nil iota",
        types: """
        bool byte complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune string uint uint8 uint16
        uint32 uint64 uintptr any comparable
        """,
        fns: "append cap clear close complex copy delete imag len make max min new panic print println real recover",
        sq: .character, bt: .rawString, [.noCapitalizedCallAsType]
    )

    static let rust = lang(
        """
        as async await break const continue crate dyn else extern for if impl in let loop match mod move mut pub ref
        return self Self static super unsafe use where while yield macro_rules
        """,
        fn: "fn", typeKw: "struct enum trait type union", consts: "true false",
        types: "i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 f64 bool char str",
        hash: .rustAttribute, sq: .characterOrLifetime, prefix: .rust,
        [.nestedComments, .multilineDoubleQuotes, .bangMacros]
    )

    static let javascript = lang(
        jsKeywords, fn: "function", typeKw: "class extends new", consts: "true false null undefined NaN Infinity",
        hash: .privateName, bt: .template,
        [.atAttributes, .regexLiterals, .dollarInIdentifiers, .colonProperties, .shebang]
    )

    static let typescript = lang(
        jsKeywords + """
         abstract declare keyof namespace private protected public readonly unique infer is asserts satisfies override
        module global accessor
        """,
        fn: "function", typeKw: "class interface type enum extends implements new",
        consts: "true false null undefined NaN Infinity",
        types: "string number boolean any unknown never object symbol bigint",
        hash: .privateName, bt: .template, [.atAttributes, .regexLiterals, .dollarInIdentifiers, .shebang]
    )

    static let python = lang(
        """
        and as assert async await break continue del elif else except finally for from global if import in is lambda
        nonlocal not or pass raise return try while with yield
        """,
        fn: "def", typeKw: "class", consts: "True False None NotImplemented Ellipsis __debug__",
        types: "int float str bool list dict set tuple bytes bytearray object complex frozenset type",
        fns: """
        print len range open isinstance issubclass super enumerate zip map filter sorted reversed sum min max abs any
        all repr getattr setattr hasattr delattr iter next input format id hash callable vars dir
        """,
        hash: .comment, prefix: .python, [.noSlashComments, .atAttributes, .atAttributesLineStart, .tripleQuotes]
    )

    static let ruby = lang(
        """
        alias and begin break case defined? do else elsif end ensure for if in next not or redo rescue retry return
        self super then undef unless until when while yield __method__ require require_relative include extend prepend
        attr_reader attr_writer attr_accessor private protected public raise loop lambda proc module_function
        """,
        fn: "def", typeKw: "class module", consts: "true false nil __FILE__ __LINE__ __dir__",
        hash: .comment, bt: .command, interp: .ruby,
        [
            .noSlashComments, .rubyBlockComments, .rubySigils, .rubySymbols,
            .multilineDoubleQuotes, .regexLiterals, .rubyMethodSuffixes, .colonProperties,
        ]
    )

    static let php = lang(
        """
        abstract and array as break callable case catch clone const continue declare default do echo else elseif empty
        enddeclare endfor endforeach endif endswitch endwhile final finally for foreach global goto if include
        include_once instanceof insteadof isset list match namespace or print private protected public readonly require
        require_once return static switch throw try unset use var while xor yield int float bool string void mixed
        never iterable object self parent
        """,
        fn: "function fn", typeKw: "class interface trait enum extends implements new", consts: "true false null",
        ci: true, hash: .comment, bt: .command, interp: .php,
        [.dollarVariables, .multilineDoubleQuotes, .phpTags, .arrowMembers]
    )

    static let sql = lang(
        """
        add all alter and any as asc authorization backup begin between by cascade case check column commit constraint
        create cross current_date current_time current_timestamp database declare default delete desc distinct drop
        else end escape except exec execute exists explain fetch filter first for foreign from full function grant
        group having if ilike in index inner insert intersect into is join key last lateral left like limit
        materialized natural not nulls of offset on only or order outer over partition primary procedure recursive
        references rename replace restrict returning revoke right rollback row rows schema select set table temporary
        temp then to top transaction trigger truncate union unique update using values view when where window with
        without zone language returns replace analyze vacuum
        """,
        consts: "null true false unknown",
        types: """
        int integer bigint smallint tinyint decimal numeric real float double precision varchar char character text
        boolean bool date time timestamp timestamptz interval uuid json jsonb serial bigserial blob bytea money
        nvarchar nchar clob datetime
        """,
        ci: true, bt: .identifier,
        [
            .noSlashLineComments, .dashDashComments, .sqlParameters, .doubledQuoteEscapes,
            .noCapitalizedTypes, .adjacentCallOnly, .noAllCapsConstants,
        ]
    )
}
