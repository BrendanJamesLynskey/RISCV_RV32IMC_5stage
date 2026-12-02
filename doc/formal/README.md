# Formal document set

The core's four controlled documents, written in the conventional form used for IP deliverables and built to PDF
for download from the project site:

| Document | Number | Source | Conventions it follows |
|---|---|---|---|
| Requirements Specification | BRV32P-RS | [BRV32P-RS.md](BRV32P-RS.md) | ISO/IEC/IEEE 29148 layout: identified requirements, acceptance criteria, verification method, status, rationale |
| Design Specification | BRV32P-DS | [BRV32P-DS.md](BRV32P-DS.md) | Micro-architecture specification: block diagram, interfaces, pipeline, each unit, clocks and resets, memory map, CSRs, encodings, parameters, design decisions |
| Verification Plan | BRV32P-VP | [BRV32P-VP.md](BRV32P-VP.md) | Strategy, environments, testpoints, coverage model, sign-off criteria and status, gaps and risks (IEEE 1012 terms) |
| Datasheet | BRV32P-DSH | [BRV32P-DSH.md](BRV32P-DSH.md) | IP-core datasheet: features, key figures, block diagram, ports, parameters, performance, implementation results, known limitations |

## Rules for these documents

- **The requirements and results have one source.** The requirement tables, the traceability table and the test plan
  are copied in at build time from [../specification.md](../specification.md) and [../verification/](../verification/)
  with `@@table` and `@@include`, so a PDF cannot disagree with them. Prose quotes numbers from the documents
  in `doc/`, and names the one it came from.
- **Status is stated plainly.** A requirement that is not met says so, with what is next. Each figure says whether it was
  measured on the board, came from simulation, or is a tool estimate.
- **Figures** are SVG files in [fig/](fig/), named after their document (`ds_pipeline.svg`); generated ones come from a
  `fig/make_<prefix>_figs.py` script beside them.

## Building

```
tools/docs/build_docs.py          # HTML in build/docs/, PDF in site/docs/ (needs Chrome and puppeteer)
tools/docs/build_docs.py --html   # HTML only
tools/docs/build_docs.py --check  # CI: each PDF matches the hash of its sources (site/docs/manifest.json)
```
