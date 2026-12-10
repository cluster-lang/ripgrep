// ==============================================================================
// Module:      Semantic AST Code Search Engine (ast_search.cl)
// Project:     Cluster Ripgrep (High-Performance Recursive Search Engine)
// Description: Queries `cl2 ide-query` compiler JSON telemetry to search symbols,
//              functions, structs/models, enums, and type signatures across
//              Cluster (.cl / .zk) codebases.
// ==============================================================================

import "std/sysutil.cl"
import "src/printer.cl"

model AstSymbol:
    name: string
    kind: string
    sym_type: string
    sig: string
    line: int

fn _ast_shell_q(s: string) -> string:
    let mut out: string = "'"
    let mut i: int = 0
    let n: int = len(s)
    while i < n:
        c := byte_at(s, i)
        if c == 39:
            out = out + "'\\''"
        else:
            out = out + chr(c)
        i = i + 1
    return out + "'"

fn ast_find_cl2_bin() -> string:
    env_p := sys_env_get("CLUSTER_CL2")
    if len(env_p) > 0 and file_exists(env_p) == 1:
        return env_p
    if file_exists("./bin/cl2") == 1:
        return "./bin/cl2"
    if file_exists("../bin/cl2") == 1:
        return "../bin/cl2"
    if file_exists("../../bin/cl2") == 1:
        return "../../bin/cl2"
    path_cl2 := sys_str_trim(sys_exec_capture("command -v cl2 2>/dev/null || true"))
    if len(path_cl2) > 0:
        return path_cl2
    return ""

fn _ast_extract_json_str(obj: string, key: string) -> string:
    pat := "\"" + key + "\":\""
    idx := sys_str_find_from(obj, pat, 0)
    if idx < 0:
        return ""
    let mut pos: int = idx + len(pat)
    let n: int = len(obj)
    let mut out: string = ""
    while pos < n:
        c := byte_at(obj, pos)
        if c == 92 and pos + 1 < n:
            nxt := byte_at(obj, pos + 1)
            out = out + chr(nxt)
            pos = pos + 2
        elif c == 34:
            break
        else:
            out = out + chr(c)
            pos = pos + 1
    return out

fn _ast_extract_json_int(obj: string, key: string) -> int:
    pat := "\"" + key + "\":"
    idx := sys_str_find_from(obj, pat, 0)
    if idx < 0:
        return 0
    let mut pos: int = idx + len(pat)
    let n: int = len(obj)
    let mut digits: string = ""
    while pos < n:
        c := byte_at(obj, pos)
        if c >= 48 and c <= 57:
            digits = digits + chr(c)
            pos = pos + 1
        else:
            break
    if len(digits) == 0:
        return 0
    return to_int(digits)

fn ast_parse_ide_query_symbols(json_text: string) -> vector[AstSymbol]:
    let out: vector[AstSymbol] = []
    arr_start := sys_str_find_from(json_text, "\"symbols\":[", 0)
    if arr_start < 0:
        return out

    let n: int = len(json_text)
    let mut pos: int = arr_start + 10
    while pos < n:
        c := byte_at(json_text, pos)
        if c == 93:
            break
        if c == 123:
            let mut depth: int = 0
            let mut in_str: int = 0
            let obj_start: int = pos
            let mut cur: int = pos
            while cur < n:
                ch := byte_at(json_text, cur)
                if ch == 92 and in_str == 1:
                    cur = cur + 2
                    continue
                if ch == 34:
                    if in_str == 1:
                        in_str = 0
                    else:
                        in_str = 1
                elif in_str == 0:
                    if ch == 123:
                        depth = depth + 1
                    elif ch == 125:
                        depth = depth - 1
                        if depth == 0:
                            obj := substring(json_text, obj_start, cur - obj_start + 1)
                            s_name := _ast_extract_json_str(obj, "name")
                            s_kind := _ast_extract_json_str(obj, "kind")
                            s_type := _ast_extract_json_str(obj, "type")
                            s_sig := _ast_extract_json_str(obj, "sig")
                            s_line := _ast_extract_json_int(obj, "line")
                            if len(s_name) > 0:
                                out.push(AstSymbol(s_name, s_kind, s_type, s_sig, s_line))
                            pos = cur
                            break
                cur = cur + 1
        pos = pos + 1

    return out

fn _ast_symbol_matches(&sym: AstSymbol, query: string, ignore_case: int, word_boundary: int) -> int:
    if len(query) == 0:
        return 1
    let mut q: string = query
    let mut s_name: string = sym.name
    let mut s_sig: string = sym.sig
    let mut s_type: string = sym.sym_type
    if ignore_case == 1:
        q = sys_str_lower(q)
        s_name = sys_str_lower(s_name)
        s_sig = sys_str_lower(s_sig)
        s_type = sys_str_lower(s_type)

    if word_boundary == 1:
        if s_name == q or s_type == q:
            return 1
        return 0

    if string_contains(s_name, q) == 1 or string_contains(s_sig, q) == 1 or string_contains(s_type, q) == 1:
        return 1
    return 0

fn ast_search_file(filepath: string, query: string, ignore_case: int, word_boundary: int, cl2_bin: string, &cfg: PrintConfig) -> int:
    if string_contains(filepath, ".cl") == 0 and string_contains(filepath, ".zk") == 0:
        return 0
    if len(cl2_bin) == 0:
        return 0

    json_out := sys_exec_capture(_ast_shell_q(cl2_bin) + " ide-query " + _ast_shell_q(filepath) + " 1 1 2>/dev/null || true")
    syms := ast_parse_ide_query_symbols(json_out)

    let hits: vector[AstSymbol] = []
    let mut i: int = 0
    while i < len(syms):
        let sym: AstSymbol = syms[i]
        if _ast_symbol_matches(sym, query, ignore_case, word_boundary) == 1:
            hits.push(sym)
            if cfg.max_count > 0 and len(hits) >= cfg.max_count:
                break
        i = i + 1

    let hit_n: int = len(hits)
    if hit_n == 0:
        return 0

    if cfg.quiet == 1:
        return hit_n

    if cfg.files_only == 1:
        if cfg.color_enabled == 1:
            println(color_magenta() + filepath + color_reset())
        else:
            println(filepath)
        return hit_n

    if cfg.count_only == 1:
        if cfg.color_enabled == 1:
            println(color_magenta() + filepath + color_reset() + ":" + str(hit_n))
        else:
            println(filepath + ":" + str(hit_n))
        return hit_n

    let mut h_idx: int = 0
    while h_idx < hit_n:
        let sym: AstSymbol = hits[h_idx]
        if cfg.json_output == 1:
            println("{\"type\":\"ast_symbol\",\"data\":{\"path\":{\"text\":\"" + filepath + "\"},\"line_number\":" + str(sym.line) + ",\"name\":\"" + sym.name + "\",\"kind\":\"" + sym.kind + "\",\"type\":\"" + sym.sym_type + "\",\"sig\":\"" + sym.sig + "\"}}")
        else:
            let mut prefix: string = filepath + ":" + str(sym.line) + ":"
            if cfg.color_enabled == 1:
                prefix = color_magenta() + filepath + color_reset() + ":" + color_green() + str(sym.line) + color_reset() + ":"
                println(prefix + color_cyan() + "[" + sym.kind + "]" + color_reset() + " " + sym.sig)
            else:
                println(prefix + "[" + sym.kind + "] " + sym.sig)
        h_idx = h_idx + 1

    return hit_n
