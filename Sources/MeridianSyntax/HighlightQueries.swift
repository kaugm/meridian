/// Meridian's own highlight queries, one per language, written against
/// each grammar's node types.
///
/// The grammars ship queries too, but they disagree on precedence (JSON's
/// expects the first matching pattern to win, YAML's the last), TOML's
/// colours a whole `key = value` line as a key, and HCL has none. Ours
/// follow one rule, which `SyntaxHighlighter` applies: a node inside
/// another wins, and for the same node the later pattern wins. Captures
/// are `SyntaxRole` names. Keeping them in code also means no resource
/// bundle has to ship inside the app.
enum HighlightQueries {
    static func source(for language: SyntaxLanguage) -> String {
        switch language {
        case .json: json
        case .yaml: yaml
        case .hcl: hcl
        case .bash: bash
        case .markdown: markdown
        case .dockerfile: dockerfile
        case .toml: toml
        case .python: python
        case .javascript: javascript
        case .swift: swift
        }
    }

    static let json = """
        (string) @string
        (escape_sequence) @escape
        (number) @number
        [(true) (false) (null)] @constant
        (comment) @comment
        (pair key: (string) @property)
        """

    static let yaml = """
        [(double_quote_scalar) (single_quote_scalar) (block_scalar) (string_scalar)] @string
        (escape_sequence) @escape
        [(integer_scalar) (float_scalar)] @number
        [(boolean_scalar) (null_scalar)] @constant
        (comment) @comment
        [(anchor_name) (alias_name)] @label
        (tag) @type
        [(yaml_directive) (tag_directive) (reserved_directive)] @keyword
        (block_mapping_pair
          key: (flow_node [(double_quote_scalar) (single_quote_scalar)] @property))
        (block_mapping_pair
          key: (flow_node (plain_scalar (string_scalar) @property)))
        (flow_pair
          key: (flow_node [(double_quote_scalar) (single_quote_scalar)] @property))
        (flow_pair
          key: (flow_node (plain_scalar (string_scalar) @property)))
        """

    static let hcl = """
        (comment) @comment
        [(string_lit) (quoted_template) (heredoc_template)] @string
        [(heredoc_start) (heredoc_identifier)] @keyword
        (numeric_lit) @number
        [(bool_lit) (null_lit)] @constant
        ["for" "in" "if" "else" "endif" "endfor"] @keyword
        (block (identifier) @keyword)
        (block (string_lit) @type)
        (attribute (identifier) @property)
        (function_call (identifier) @function)
        (template_interpolation) @variable
        [(template_interpolation_start) (template_interpolation_end)] @escape
        ((variable_expr (identifier) @keyword)
          (#match? @keyword "^(var|local|module|data|each|count|path|terraform|self)$"))
        """

    static let bash = """
        [(string) (raw_string) (ansi_c_string) (heredoc_body) (heredoc_start)] @string
        (comment) @comment
        [(number) (file_descriptor)] @number
        (command_name) @function
        (function_definition name: (word) @function)
        (variable_name) @variable
        [(command_substitution) (process_substitution) (expansion) (simple_expansion)] @variable
        ((command argument: (word) @constant) (#match? @constant "^-"))
        [
          "case" "do" "done" "elif" "else" "esac" "export" "fi" "for" "function"
          "if" "in" "select" "then" "unset" "until" "while"
          "declare" "local" "readonly" "typeset"
        ] @keyword
        """

    static let markdown = """
        [(atx_heading) (setext_heading)] @heading
        [(indented_code_block) (fenced_code_block)] @literal
        (info_string) @keyword
        [(link_destination) (link_label)] @link
        [
          (list_marker_plus) (list_marker_minus) (list_marker_star)
          (list_marker_dot) (list_marker_parenthesis) (thematic_break)
          (block_quote_marker)
        ] @keyword
        (backslash_escape) @escape
        """

    static let dockerfile = """
        [
          "FROM" "AS" "RUN" "CMD" "LABEL" "EXPOSE" "ENV" "ADD" "COPY" "ENTRYPOINT"
          "VOLUME" "USER" "WORKDIR" "ARG" "ONBUILD" "STOPSIGNAL" "HEALTHCHECK"
          "SHELL" "MAINTAINER" "CROSS_BUILD"
          (heredoc_marker) (heredoc_end)
        ] @keyword
        (comment) @comment
        [(double_quoted_string) (single_quoted_string) (json_string) (heredoc_line)] @string
        (escape_sequence) @escape
        (image_name) @type
        (param) @constant
        [(expansion) (variable)] @variable
        """

    static let toml = """
        (comment) @comment
        (string) @string
        (escape_sequence) @escape
        [(integer) (float) (offset_date_time) (local_date_time) (local_date) (local_time)] @number
        (boolean) @constant
        [(bare_key) (quoted_key)] @property
        (table [(bare_key) (quoted_key)] @type)
        (table (dotted_key [(bare_key) (quoted_key)] @type))
        (table_array_element [(bare_key) (quoted_key)] @type)
        (table_array_element (dotted_key [(bare_key) (quoted_key)] @type))
        """

    // Plain identifiers, operators and punctuation stay in the text colour,
    // as in the other languages; names are coloured where they are
    // declared or called, so code doesn't turn into a wall of colour.

    static let python = """
        (comment) @comment
        (string) @string
        (escape_sequence) @escape
        (interpolation) @variable
        (interpolation ["{" "}"] @escape)
        [(integer) (float)] @number
        [(true) (false) (none)] @constant
        ((identifier) @constant (#match? @constant "^[A-Z][A-Z0-9_]+$"))
        ((identifier) @keyword (#match? @keyword "^(self|cls)$"))
        [
          "and" "as" "assert" "async" "await" "break" "case" "class" "continue"
          "def" "del" "elif" "else" "except" "exec" "finally" "for" "from" "global"
          "if" "import" "in" "is" "lambda" "match" "nonlocal" "not" "or" "pass"
          "print" "raise" "return" "try" "while" "with" "yield"
        ] @keyword
        (decorator) @label
        (attribute attribute: (identifier) @property)
        (keyword_argument name: (identifier) @property)
        (type (identifier) @type)
        (class_definition name: (identifier) @type)
        (function_definition name: (identifier) @function)
        (call function: (identifier) @function)
        (call function: (attribute attribute: (identifier) @function))
        """

    static let javascript = """
        (comment) @comment
        [(string) (template_string) (regex)] @string
        (escape_sequence) @escape
        (template_substitution) @variable
        (template_substitution ["${" "}"] @escape)
        (number) @number
        [(true) (false) (null) (undefined)] @constant
        ((identifier) @type (#match? @type "^[A-Z][a-z0-9]"))
        ((identifier) @constant (#match? @constant "^[A-Z_][A-Z0-9_]+$"))
        [(this) (super)] @keyword
        [
          "as" "async" "await" "break" "case" "catch" "class" "const" "continue"
          "debugger" "default" "delete" "do" "else" "export" "extends" "finally"
          "for" "from" "function" "get" "if" "import" "in" "instanceof" "let"
          "new" "of" "return" "set" "static" "switch" "throw" "try" "typeof"
          "var" "void" "while" "with" "yield"
        ] @keyword
        [(property_identifier) (shorthand_property_identifier)] @property
        (jsx_opening_element name: (_) @property)
        (jsx_closing_element name: (_) @property)
        (jsx_self_closing_element name: (_) @property)
        (class_declaration name: (identifier) @type)
        (new_expression constructor: (identifier) @type)
        (function_declaration name: (identifier) @function)
        (function_expression name: (identifier) @function)
        (method_definition name: (property_identifier) @function)
        (variable_declarator
          name: (identifier) @function
          value: [(function_expression) (arrow_function)])
        (call_expression function: (identifier) @function)
        (call_expression function: (member_expression property: (property_identifier) @function))
        """

    static let swift = """
        [(comment) (multiline_comment)] @comment
        [(line_string_literal) (multi_line_string_literal) (raw_string_literal)] @string
        (str_escaped_char) @escape
        (interpolated_expression) @variable
        (line_string_literal ["\\\\(" ")"] @escape)
        (multi_line_string_literal ["\\\\(" ")"] @escape)
        (regex_literal) @string
        [(integer_literal) (hex_literal) (oct_literal) (bin_literal) (real_literal)] @number
        [(boolean_literal) (nil_literal)] @constant
        (special_literal) @constant
        (type_identifier) @type
        [(self_expression) (super_expression)] @keyword
        [
          "actor" "any" "as" "associatedtype" "async" "await" "break" "case" "class"
          "continue" "deinit" "didSet" "do" "enum" "extension" "fallthrough" "for"
          "func" "get" "guard" "if" "import" "in" "init" "inout" "is" "let" "macro"
          "operator" "protocol" "repeat" "return" "set" "some" "static" "struct"
          "subscript" "switch" "typealias" "var" "while" "willSet"
          (throws) (else) (where_keyword) (default_keyword) (throw_keyword)
          (catch_keyword) (try_operator) (getter_specifier) (setter_specifier)
          (visibility_modifier) (member_modifier) (function_modifier)
          (property_modifier) (parameter_modifier) (inheritance_modifier)
          (mutation_modifier) (ownership_modifier)
        ] @keyword
        [(directive) (diagnostic)] @keyword
        (attribute) @label
        (navigation_suffix suffix: (simple_identifier) @property)
        (value_argument name: (value_argument_label (simple_identifier) @property))
        (enum_entry name: (simple_identifier) @property)
        (function_declaration name: (simple_identifier) @function)
        (protocol_function_declaration name: (simple_identifier) @function)
        (call_expression (simple_identifier) @function)
        (call_expression (navigation_expression suffix: (navigation_suffix suffix: (simple_identifier) @function)))
        """
}
