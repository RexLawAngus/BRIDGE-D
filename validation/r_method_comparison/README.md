# Granwald comparison with R methods (post-release supplement)

This directory provides the scripts and full-precision item-level results underlying manuscript Section 5.4 and Supplementary Table S6. It is added to `main` after BRIDGE-D v1.0.0. The v1.0.0 tag/release and its existing Zenodo archive remain unchanged; cite this directory at the commit containing the analysis when citing the supplement.

## Files and analysis

- `prepare_inputs.py`: reuse the published Granwald selection (`AC_fails <= 2`) and executable TOML scoring, and export the identical 524-by-49 scored matrix, metadata and signed PCA coordinates.
- `run_granwald_r_comparison.R`: Spearman and `cor_auto` GLASSO EGA; 500 parametric bootEGA iterations; parallel analysis; 3-specific-factor and data-driven sensitivity Schmid-Leiman models with `fm="minres"`.
- `outputs/item_assignments_comparison.csv`: 49 items by 14 columns, using psych 2.6.9. This file supplies Table S6.
- `outputs/run_manifest.json`: sample size, seed, exact package versions and SHA-256 checksums for the published result. This file records the original result and is not overwritten by reruns.

All stochastic calls use seed 20261127. EGA community numbers are nominal. `bridge_d_pc1` through `bridge_d_pc4` are signed item PCA loadings of the Spearman matrix. The historical map exported only PC1 and PC2; preparation extends the same decomposition to PC3 and PC4. `bifactor3_g` and `bifactor3_f1` through `bifactor3_f3` are signed Schmid-Leiman loadings; the general-factor sign is oriented toward PC1.

## Reproduce

Use a checkout of the BRIDGE-D repository containing this directory. Python requires the repository dependencies (numpy, pandas, scipy, scikit-learn). The recorded R environment is R 4.3.3, EGAnet 2.2.0, psych 2.6.9, jsonlite 2.0.0, GPArotation 2024.3.1 and mnormt 2.1.1. The R script enforces EGAnet 2.2.0 and psych 2.6.9; retain the recorded dependency versions for comparison. Packages may be installed in an analysis-local `.rlib` or selected through `R_LIBS_USER`; no package installer runs automatically.

Obtain the original public Granwald CSV from its cited source (https://doi.org/10.5281/zenodo.17514160). This supplement does not redistribute participant data and neither script downloads data. The expected SHA-256 is `f31cbd0a9949b2867e7294721e57f9502290cfee9445d8e73ddc15236e6949e1`.

From the repository root:

```sh
python validation/r_method_comparison/prepare_inputs.py --data /path/to/extracted_data_networkPriors.csv
Rscript validation/r_method_comparison/run_granwald_r_comparison.R
```

`--repo-root` and `--out` allow preparation against another checkout or into another analysis directory. If `--out` is changed, place the R runner alongside that `inputs/` directory before running. `--reference-dir /path/to/historical/full` optionally verifies historical PC1-PC2 coordinates and the association matrix. It is not needed to reproduce the decomposition.

The R runner writes CSV, JSON, a concise Markdown summary, `sessionInfo.txt`, warnings and raw RDS objects under its own `outputs/`. Running it can overwrite the tracked item CSV in the working checkout; use a separate local copy to retain the checked-in result. `--skip-bootstrap` permits a short execution check and marks stability as skipped; omit the flag for the full analysis. The full run uses one bootstrap worker and a 180-second limit for bootEGA; errors or timeouts are logged while the remaining results are retained.

## Interpretation

PCA loadings, regularized partial-correlation communities and Schmid-Leiman factors estimate different objects. The scripts report descriptive alignment and method/content diagnostics. Single-fit timings exclude shared input preparation, cover different operations and do not establish an end-to-end speed ranking. Historical BRIDGE-D runtime was not recorded; preparation separately times a bootstrap-free map fit.

The psych 2.6.9 rerun reproduced the original 2.5.3 item assignments, loadings and manuscript indices. Some additional fit/score diagnostics returned in raw psych model objects differ between versions, including empirical residual chi-square, RMS and score-determinacy fields. Use the recorded version when quoting those diagnostics.
