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
}
