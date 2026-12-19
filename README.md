# Cluster Ripgrep: High-Performance Recursive Search Engine

> [!IMPORTANT]
> **Project Status: Active Development**  
> This project is currently under active development. Developers, researchers, and AI agents are invited to explore the codebase, test native builds, and contribute! See [Contribution Guidelines & Zero-Dependency Rule](#-contribution-guidelines--zero-dependency-rule) below.

**Author:** zk-mohammad <zk-mohammad@proton.me>  
**Organization:** [cluster-lang](https://github.com/cluster-lang)  
**License:** Cluster Community & Fair-Source License (CCFL v2.0 / Strict-Distribution)  

A blazing-fast, line-oriented recursive regex and pattern search engine implemented in pure Cluster with zero external runtime dependencies. Compiled to a standalone native binary via the Cluster LLVM `-O3` compiler pipeline.

---

## ⚡ Cluster v2 Capabilities & Verified Benchmark (Linux x86-64)

- **Borrow-Checked & Formatter-Clean:** Migrated to Cluster v2 shared `&` borrows (`0` `E4001` errors on `cl check` / `cl build`, `cl fmt --check` clean).
- **AVX2 SIMD `<32 x i8>` Literal Prefilter:** Uses `std/simd.cl` (`U8x32` / `simd_u8x32_eq_mask`) for fast single-pass literal scanning without full-file line string concats.
- **Semantic AST Search (`--ast <query>`):** Calls `cl2 ide-query` compiler JSON telemetry (`src/ast_search.cl`) to search functions, structs, and type signatures across `.cl`/`.zk` codebases.

Benchmarked over 20 runs on `cluster_compiler/v2/zkc2.zk` (`37,240` lines, exact parity `751` matches vs `751` in `/usr/bin/grep`):

| Command | `min` (ms) | `p50` (ms) | `avg` (ms) | Binary Footprint |
| :--- | ---: | ---: | ---: | ---: |
| `cluster-rg -c --color never "fn " zkc2.zk` | `2.474` | `2.757` | `2.877` | `179,384` bytes |
| `/usr/bin/grep -c -F "fn " zkc2.zk` | `0.418` | `0.493` | `0.586` | System C binary |
| `cluster-rg --color never "emit_line" zkc2.zk` | `5.446` | `5.727` | `5.731` | `179,384` bytes |
| `/usr/bin/grep -n -F "emit_line" zkc2.zk` | `0.885` | `1.144` | `1.144` | System C binary |

---

## 🛠️ Architecture & Modules

Cluster Ripgrep is organized into 4 modular components under `src/`:

```
ripgrep/
├── bin/
│   └── cluster-rg       # Standalone 179,384-byte native executable (LLVM -O3 + AVX2)
├── src/
│   ├── matcher.cl       # Boyer-Moore-Horspool, SIMD U8x32 helpers & Regex Engine
│   ├── walk.cl          # Recursive Directory Walker, .gitignore Parser & Binary Detector
│   ├── printer.cl       # Output Formatter, AVX2 SIMD Buffer Scan & ANSI Highlighting
│   ├── ast_search.cl    # Semantic AST symbol/type search via cl2 ide-query telemetry
│   └── main.cl          # Command-Line Parser and Execution Dispatcher
└── tests/
    └── test_ripgrep.cl  # 23-Phase Verification Test Suite (LLVM -O3 & ASan clean)
```

---

## 🚀 Supported Commands & Flags

| Flag | Description | Example |
| :--- | :--- | :--- |
| `-i, --ignore-case` | Case-insensitive matching | `cluster-rg -i "pattern"` |
| `-v, --invert-match` | Select non-matching lines | `cluster-rg -v "exclude"` |
| `-n, --line-number` | Show 1-based line numbers (default on) | `cluster-rg -n "fn main"` |
| `-N, --no-line-number` | Suppress line numbers | `cluster-rg -N "fn main"` |
| `-c, --count` | Output count of matching lines per file | `cluster-rg -c "TODO"` |
| `-l, --files-with-matches` | Print only paths with matches | `cluster-rg -l "import"` |
| `-w, --word-regexp` | Match only complete words | `cluster-rg -w "cat"` |
| `-F, --fixed-strings` | Treat pattern as literal string | `cluster-rg -F "a.*b"` |
| `--ast` | Search AST symbols & types (`cl2 ide-query`) | `cluster-rg --ast "MatchResult" src/` |
| `-C, --context <N>` | Show N lines before and after match | `cluster-rg -C 2 "panic"` |
| `-A, --after-context <N>` | Show N lines after match | `cluster-rg -A 3 "fn "` |
| `-B, --before-context <N>` | Show N lines before match | `cluster-rg -B 3 "return"` |
| `--hidden` | Search hidden files and dotfiles | `cluster-rg --hidden "secret"` |
| `--no-ignore` | Do not respect `.gitignore` files | `cluster-rg --no-ignore "build"` |
| `--color <WHEN>` | Color mode (`always`, `never`, `auto`) | `cluster-rg --color never "test"` |

---

## 🤝 Contribution Guidelines & Zero-Dependency Rule

The fundamental mission of **Cluster** is to eliminate external dependency bloat and provide a self-contained, high-performance ecosystem.

### Core Rules for Contributions:
1. **100% Pure Cluster (`.cl`):** All search algorithms, walkers, and formatters must be written purely in Cluster.
2. **Zero Foreign Dependencies:** Absolutely no external C/C++ third-party library dependencies, no external header packages, and no platform-locked runtimes.
3. **Compiler-Only Execution:** Every program must compile and run using **only the Cluster compiler (`cluster`)** with zero external tooling requirements.
4. **Universal Device Portability:** Code must compile natively across all devices and architectures (x86-64, ARM64, embedded) with consistent deterministic behavior.

---

## 🧪 Automated Test Suite

Run the full 23-phase automated test suite:
```bash
cl build tests/test_ripgrep.cl --asan -o /tmp/test_rg && /tmp/test_rg
```

---

## 📜 License & Commercial Terms

This software is released under the **Cluster Community & Fair-Source License (CCFL v2.0 / Strict-Distribution)**:

- **100% Free for Independent & Research Use:**
  - Individual software developers, students, educators, academic researchers, non-profits, and scientific research groups have full rights to inspect, test, run, compile, and contribute without any license fees (any modification or derivative reproduction strictly requires prior written permission, including for research).
- **Commercial Enterprise License Required:**
  - Commercial companies, startups, and for-profit businesses using Cluster Ripgrep in commercial products, SaaS services, proprietary closed-source systems, or revenue-generating operations are required to purchase a commercial license.
  - Contact: **`zk-mohammad@proton.me`** (`mohammadzaid/(cluster)`).

