// ==============================================================================
// Module:      Terminal Output & Highlighting Engine (printer.cl)
// Project:     Cluster Ripgrep (High-Performance Recursive Search Engine)
// Author:      zk-mohammad <zk-mohammad@proton.me>
// License:     Cluster Community & Fair-Source License (CCFL v2.0)
// Description: Terminal formatting, ANSI color rendering, context line buffering,
//              AVX2 SIMD literal buffer prefilter, match replacement, JSON lines,
//              and borrow-checked file search matching ripgrep conventions.
// ==============================================================================

import "src/matcher.cl"

model PrintConfig:
    show_line_numbers: int
    count_only: int
    files_only: int
    invert_match: int
    color_enabled: int
    context_before: int
    context_after: int
    max_count: int
    quiet: int
    replace_str: string
    json_output: int

fn print_config_default() -> PrintConfig:
    return PrintConfig(1, 0, 0, 0, 1, 0, 0, 0, 0, "", 0)

fn color_magenta() -> string: return chr(27) + "[35m"
fn color_green() -> string: return chr(27) + "[32m"
fn color_bold_red() -> string: return chr(27) + "[1;31m"
fn color_cyan() -> string: return chr(27) + "[36m"
fn color_reset() -> string: return chr(27) + "[0m"

// Zero-concat line splitter using direct raw-pointer scans + substring slices
fn split_lines(content: string) -> vector[string]:
    let lines: vector[string] = []
    let sz: int = len(content)
    let mut start: int = 0
    let mut i: int = 0

    unsafe:
        p := str_cstr(content)
        while i < sz:
            b := ptr_read_u8(ptr_add(p, i))
            if b == 10:
                let mut end_i: int = i
                if end_i > start:
                    if ptr_read_u8(ptr_add(p, end_i - 1)) == 13:
                        end_i = end_i - 1
                lines.push(substring(content, start, end_i - start))
                start = i + 1
            i = i + 1

        if sz > start:
            let mut end_i: int = sz
            if ptr_read_u8(ptr_add(p, end_i - 1)) == 13:
                end_i = end_i - 1
            lines.push(substring(content, start, end_i - start))

    return lines

fn replace_spans_in_line(line: string, &spans: vector[MatchSpan], repl: string) -> string:
    if len(spans) == 0:
        return line
    let mut out: string = ""
    let mut last_idx: int = 0
    let sz: int = len(spans)
    let mut i: int = 0
    while i < sz:
        let sp: MatchSpan = spans[i]
        if sp.start_pos > last_idx:
            out = out + substring(line, last_idx, sp.start_pos - last_idx)
        out = out + repl
        last_idx = sp.end_pos
        i = i + 1
    if last_idx < len(line):
        out = out + substring(line, last_idx, len(line) - last_idx)
    return out

fn highlight_line(line: string, &spans: vector[MatchSpan], color_enabled: int) -> string:
    if color_enabled == 0:
        return line
    if len(spans) == 0:
        return line

    let mut out: string = ""
    let mut last_idx: int = 0
    let sz: int = len(spans)
    let mut i: int = 0

    while i < sz:
        let sp: MatchSpan = spans[i]
        if sp.start_pos > last_idx:
            out = out + substring(line, last_idx, sp.start_pos - last_idx)

        out = out + color_bold_red()
        out = out + substring(line, sp.start_pos, sp.end_pos - sp.start_pos)
        out = out + color_reset()
        last_idx = sp.end_pos
        i = i + 1

    if last_idx < len(line):
        out = out + substring(line, last_idx, len(line) - last_idx)

    return out

fn _print_matched_hits(filepath: string, &cfg: PrintConfig, match_count: int, &matched_line_indices: vector[int], &matched_line_texts: vector[string], &matched_results: vector[MatchResult]):
    if cfg.quiet == 1:
        return

    if cfg.files_only == 1:
        if cfg.color_enabled == 1:
            println(color_magenta() + filepath + color_reset())
        else:
            println(filepath)
        return

    if cfg.count_only == 1:
        if cfg.color_enabled == 1:
            println(color_magenta() + filepath + color_reset() + ":" + str(match_count))
        else:
            println(filepath + ":" + str(match_count))
        return

    if cfg.json_output == 1:
        let mut j_idx: int = 0
        while j_idx < len(matched_line_indices):
            l_num := matched_line_indices[j_idx]
            l_text := matched_line_texts[j_idx]
            println("{\"type\":\"match\",\"data\":{\"path\":{\"text\":\"" + filepath + "\"},\"lines\":{\"text\":\"" + l_text + "\\n\"},\"line_number\":" + str(l_num + 1) + "}}")
            j_idx = j_idx + 1
        return

    let mut m_idx: int = 0
    let total_matches: int = len(matched_line_indices)
    while m_idx < total_matches:
        line_num := matched_line_indices[m_idx]
        let res: MatchResult = matched_results[m_idx]
        line_content := matched_line_texts[m_idx]

        let mut displayed_line: string = ""
        if len(cfg.replace_str) > 0:
            displayed_line = replace_spans_in_line(line_content, res.spans, cfg.replace_str)
        else:
            displayed_line = highlight_line(line_content, res.spans, cfg.color_enabled)

        let mut line_str: string = ""
        if cfg.show_line_numbers == 1:
            if cfg.color_enabled == 1:
                line_str = color_green() + str(line_num + 1) + color_reset() + ":"
            else:
                line_str = str(line_num + 1) + ":"

        if cfg.color_enabled == 1:
            println(color_magenta() + filepath + color_reset() + ":" + line_str + displayed_line)
        else:
            println(filepath + ":" + line_str + displayed_line)

        m_idx = m_idx + 1

// Fast AVX2 SIMD whole-buffer literal search (case-sensitive, no context/invert)
fn search_file_literal_simd(filepath: string, content: string, &reg: RegexPattern, &cfg: PrintConfig) -> int:
    let sz: int = len(content)
    let plen: int = reg.bm.pat_len
    if plen == 0 or sz < plen:
        return 0

    let pat: string = reg.bm.pat
    let p0: int = byte_at(pat, 0)
    let limit: int = sz - plen + 1

    let pat_vec: U8x32 = simd_splat_u8x32(p0)
    let nl_vec: U8x32 = simd_splat_u8x32(10)

    let mut match_count: int = 0
    let matched_line_indices: vector[int] = []
    let matched_line_texts: vector[string] = []
    let matched_results: vector[MatchResult] = []

    let mut pos: int = 0
    let mut line_num: int = 0
    let mut hit_max: int = 0
    let mut track_lines: int = 0
    if cfg.count_only == 0 and cfg.files_only == 0 and cfg.quiet == 0 and (cfg.show_line_numbers == 1 or cfg.json_output == 1):
        track_lines = 1
    let mut fast_count: int = 0
    if (cfg.count_only == 1 or cfg.files_only == 1 or cfg.quiet == 1) and reg.word_boundary == 0:
        fast_count = 1

    unsafe:
        p_base := str_cstr(content)
        p_pat := str_cstr(pat)

        while pos + 32 <= limit and hit_max == 0:
            p_cur := ptr_add(p_base, pos)
            m_pat := simd_u8x32_eq_mask(p_cur, pat_vec.p)
            if m_pat == 0:
                if track_lines == 1:
                    m_nl := simd_u8x32_eq_mask(p_cur, nl_vec.p)
                    if m_nl != 0:
                        line_num = line_num + popcount_u32(m_nl)
                pos = pos + 32
            else:
                let chunk_end: int = pos + 32
                let mut k: int = pos
                let mut jumped: int = 0
                while k < chunk_end:
                    b := ptr_read_u8(ptr_add(p_base, k))
                    if b == 10:
                        if track_lines == 1:
                            line_num = line_num + 1
                        k = k + 1
                    elif b == p0:
                        let mut full_ok: int = 1
                        let mut pj: int = 1
                        while pj < plen:
                            if ptr_read_u8(ptr_add(p_base, k + pj)) != ptr_read_u8(ptr_add(p_pat, pj)):
                                full_ok = 0
                                break
                            pj = pj + 1

                        if full_ok == 1:
                            let mut le: int = k + plen
                            while le < sz and ptr_read_u8(ptr_add(p_base, le)) != 10:
                                le = le + 1

                            if fast_count == 1:
                                match_count = match_count + 1
                                if cfg.quiet == 1:
                                    pat_vec.release()
                                    nl_vec.release()
                                    return 1
                                if cfg.files_only == 1 or (cfg.max_count > 0 and match_count >= cfg.max_count):
                                    hit_max = 1
                            else:
                                let mut ls: int = k
                                while ls > 0 and ptr_read_u8(ptr_add(p_base, ls - 1)) != 10:
                                    ls = ls - 1
                                let mut disp_len: int = le - ls
                                if disp_len > 0 and ptr_read_u8(ptr_add(p_base, le - 1)) == 13:
                                    disp_len = disp_len - 1
                                line_text := substring(content, ls, disp_len)
                                res := bm_find_in_line(reg.bm, line_text, reg.word_boundary)
                                if res.matched == 1:
                                    match_count = match_count + 1
                                    if cfg.quiet == 1:
                                        pat_vec.release()
                                        nl_vec.release()
                                        return 1
                                    if cfg.count_only == 0 and cfg.files_only == 0:
                                        matched_line_indices.push(line_num)
                                        matched_line_texts.push(line_text)
                                        matched_results.push(res)
                                    if cfg.files_only == 1 or (cfg.max_count > 0 and match_count >= cfg.max_count):
                                        hit_max = 1

                            if le < sz:
                                if track_lines == 1:
                                    line_num = line_num + 1
                                pos = le + 1
                            else:
                                pos = sz
                            jumped = 1
                            break
                        else:
                            k = k + 1
                    else:
                        k = k + 1

                if jumped == 0:
                    pos = chunk_end

        while pos < limit and hit_max == 0:
            b := ptr_read_u8(ptr_add(p_base, pos))
            if b == 10:
                line_num = line_num + 1
                pos = pos + 1
            elif b == p0:
                let mut full_ok: int = 1
                let mut pj: int = 1
                while pj < plen:
                    if ptr_read_u8(ptr_add(p_base, pos + pj)) != ptr_read_u8(ptr_add(p_pat, pj)):
                        full_ok = 0
                        break
                    pj = pj + 1

                if full_ok == 1:
                    let mut ls: int = pos
                    while ls > 0 and ptr_read_u8(ptr_add(p_base, ls - 1)) != 10:
                        ls = ls - 1
                    let mut le: int = pos + plen
                    while le < sz and ptr_read_u8(ptr_add(p_base, le)) != 10:
                        le = le + 1

                    let mut disp_len: int = le - ls
                    if disp_len > 0 and ptr_read_u8(ptr_add(p_base, le - 1)) == 13:
                        disp_len = disp_len - 1

                    line_text := substring(content, ls, disp_len)
                    res := bm_find_in_line(reg.bm, line_text, reg.word_boundary)
                    if res.matched == 1:
                        match_count = match_count + 1
                        if cfg.quiet == 1:
                            pat_vec.release()
                            nl_vec.release()
                            return 1
                        if cfg.count_only == 0 and cfg.files_only == 0:
                            matched_line_indices.push(line_num)
                            matched_line_texts.push(line_text)
                            matched_results.push(res)
                        if cfg.files_only == 1 or (cfg.max_count > 0 and match_count >= cfg.max_count):
                            hit_max = 1

                    if le < sz:
                        line_num = line_num + 1
                        pos = le + 1
                    else:
                        pos = sz
                else:
                    pos = pos + 1
            else:
                pos = pos + 1

    pat_vec.release()
    nl_vec.release()

    if match_count == 0:
        return 0

    _print_matched_hits(filepath, cfg, match_count, matched_line_indices, matched_line_texts, matched_results)
    return match_count

fn search_file(filepath: string, &reg: RegexPattern, &cfg: PrintConfig) -> int:
    content := file_read(filepath)

    // Use AVX2 SIMD literal fast path when eligible
    if reg.is_literal_only == 1 and reg.ignore_case == 0 and cfg.invert_match == 0 and cfg.context_before == 0 and cfg.context_after == 0 and len(reg.bm.pat) > 0:
        if string_contains(reg.bm.pat, "\n") == 0 and string_contains(reg.bm.pat, "\r") == 0:
            return search_file_literal_simd(filepath, content, reg, cfg)

    lines := split_lines(content)
    num_lines := len(lines)

    let mut match_count: int = 0
    let matched_line_indices: vector[int] = []
    let matched_results: vector[MatchResult] = []

    let mut i: int = 0
    while i < num_lines:
        line := lines[i]
        res := regex_find_in_line(reg, line)

        let mut is_hit: int = 0
        if cfg.invert_match == 1:
            if res.matched == 0:
                is_hit = 1
        else:
            if res.matched == 1:
                is_hit = 1

        if is_hit == 1:
            match_count = match_count + 1
            if cfg.quiet == 1:
                return 1
            matched_line_indices.push(i)
            matched_results.push(res)
            if cfg.max_count > 0 and match_count >= cfg.max_count:
                break
        i = i + 1

    if match_count == 0:
        return 0

    if cfg.quiet == 1:
        return match_count

    if cfg.files_only == 1:
        if cfg.color_enabled == 1:
            println(color_magenta() + filepath + color_reset())
        else:
            println(filepath)
        return match_count

    if cfg.count_only == 1:
        if cfg.color_enabled == 1:
            println(color_magenta() + filepath + color_reset() + ":" + str(match_count))
        else:
            println(filepath + ":" + str(match_count))
        return match_count

    if cfg.json_output == 1:
        let mut j_idx: int = 0
        while j_idx < len(matched_line_indices):
            l_num := matched_line_indices[j_idx]
            l_text := lines[l_num]
            println("{\"type\":\"match\",\"data\":{\"path\":{\"text\":\"" + filepath + "\"},\"lines\":{\"text\":\"" + l_text + "\\n\"},\"line_number\":" + str(l_num + 1) + "}}")
            j_idx = j_idx + 1
        return match_count

    let mut last_printed_idx: int = -1
    let mut m_idx: int = 0
    let total_matches: int = len(matched_line_indices)

    while m_idx < total_matches:
        line_num := matched_line_indices[m_idx]
        let res: MatchResult = matched_results[m_idx]

        let mut ctx_start: int = line_num - cfg.context_before
        if ctx_start < 0:
            ctx_start = 0
        if ctx_start > last_printed_idx + 1:
            if last_printed_idx >= 0:
                println("--")
            ctx_start = ctx_start
        else:
            ctx_start = last_printed_idx + 1

        let mut c_i: int = ctx_start
        while c_i < line_num:
            if c_i >= 0 and c_i < num_lines:
                ctx_line := lines[c_i]
                if cfg.color_enabled == 1:
                    println(color_magenta() + filepath + color_reset() + "-" + color_green() + str(c_i + 1) + color_reset() + "-" + ctx_line)
                else:
                    println(filepath + "-" + str(c_i + 1) + "-" + ctx_line)
                last_printed_idx = c_i
            c_i = c_i + 1

        line_content := lines[line_num]
        let mut displayed_line: string = ""
        if len(cfg.replace_str) > 0:
            displayed_line = replace_spans_in_line(line_content, res.spans, cfg.replace_str)
        else:
            displayed_line = highlight_line(line_content, res.spans, cfg.color_enabled)

        let mut line_str: string = ""
        if cfg.show_line_numbers == 1:
            if cfg.color_enabled == 1:
                line_str = color_green() + str(line_num + 1) + color_reset() + ":"
            else:
                line_str = str(line_num + 1) + ":"

        if cfg.color_enabled == 1:
            println(color_magenta() + filepath + color_reset() + ":" + line_str + displayed_line)
        else:
            println(filepath + ":" + line_str + displayed_line)
        last_printed_idx = line_num

        let mut ctx_end: int = line_num + cfg.context_after
        if ctx_end >= num_lines:
            ctx_end = num_lines - 1

        let mut a_i: int = line_num + 1
        while a_i <= ctx_end:
            if a_i < num_lines:
                ctx_line := lines[a_i]
                if cfg.color_enabled == 1:
                    println(color_magenta() + filepath + color_reset() + "-" + color_green() + str(a_i + 1) + color_reset() + "-" + ctx_line)
                else:
                    println(filepath + "-" + str(a_i + 1) + "-" + ctx_line)
                last_printed_idx = a_i
            a_i = a_i + 1

        m_idx = m_idx + 1

    return match_count
