"""Read published code/data without modifying them; export the exact scored matrix."""
import sys
sys.dont_write_bytecode = True
from pathlib import Path
import hashlib, json, importlib.util, subprocess, time, argparse
import numpy as np
import pandas as pd

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--data', type=Path, required=True, help='Locally obtained original Granwald CSV; no data are downloaded')
parser.add_argument('--repo-root', type=Path, default=Path(__file__).resolve().parents[2])
parser.add_argument('--out', type=Path, default=Path(__file__).resolve().parent)
parser.add_argument('--reference-dir', type=Path, help='Optional historical full-map export directory')
args = parser.parse_args()
HERE = args.out.resolve()
HERE.mkdir(parents=True, exist_ok=True)
ROOT = args.repo_root.resolve()
LIB = ROOT.parent
sys.path.insert(0, str(ROOT))
from bridged.instrument import Instrument
from bridged.construct_map import collect_item_values, spearman_associations, fit_construct_map

def sha(p): return hashlib.sha256(p.read_bytes()).hexdigest()
def snapshot():
    return {str(p.relative_to(ROOT)): sha(p) for p in ROOT.rglob('*') if p.is_file() and '.git' not in p.parts and '__pycache__' not in p.parts and not p.is_relative_to(HERE)}

def main():
    out = HERE / 'inputs'; out.mkdir(exist_ok=True)
    before = snapshot()
    spec = importlib.util.spec_from_file_location('original_preparation', ROOT / 'validation/construct_map_granwald/run_pca.py')
    mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
    source = args.data.resolve()
    assert sha(source) == 'f31cbd0a9949b2867e7294721e57f9502290cfee9445d8e73ddc15236e6949e1', 'Unexpected Granwald CSV hash'
    assert source.exists(), source
    configs = [ROOT/'instruments/phq9.toml', mod.HERE/'instruments/cesd20.toml', mod.HERE/'instruments/sds20.toml']
    ins = [Instrument.load(p) for p in configs]
    data = mod.prepare_data(source)
    values, meta = collect_item_values(ins, data)
    assert values.shape == (524,49) and not values.isna().any().any()
    tags = pd.read_csv(mod.HERE/'semantic_tags.csv')
    meta = meta.merge(tags, on=['instrument','item_id'], validate='one_to_one', sort=False)
    reverse = {f'{i.id}@{i.version}/{it.id}': it.reverse for i in ins for it in i.items}
    meta['reverse_keyed'] = meta['item'].map(reverse)
    meta['scale'] = meta.instrument.map({'phq9':'PHQ-9','cesd20':'CES-D','sds20':'Zung SDS'})
    meta['somatic_label'] = np.where(meta.somatic.eq(1),'somatic','non_somatic')
    meta['interpersonal_label'] = np.where(meta.interpersonal.eq(1),'interpersonal','non_interpersonal')
    r, _ = spearman_associations(values)
    eig, vec = np.linalg.eigh(r.to_numpy()); order = np.argsort(eig)[::-1]
    coords = vec[:,order[:4]] * np.sqrt(eig[order[:4]])
    for j in range(4):
        if coords[np.argmax(abs(coords[:,j])),j] < 0: coords[:,j] *= -1
        meta[f'bridge_d_pc{j+1}'] = coords[:,j]
    historical = args.reference_dir.resolve() if args.reference_dir else None
    delta = None
    rdelta = None
    if historical is not None:
        old = pd.read_csv(historical/'item_coordinates.csv')
        old = meta[['instrument','item_id']].merge(old, on=['instrument','item_id'], validate='one_to_one')
        delta = float(np.max(abs(old[['dimension_1','dimension_2']].to_numpy()-coords[:,:2])))
        assert delta < 1e-10, delta
        old_r = pd.read_csv(historical/'item_associations.csv', index_col=0)
        rdelta = float(np.max(abs(old_r.to_numpy()-r.to_numpy())))
        assert rdelta < 1e-10
    values.columns = meta.item_id
    values.to_csv(out/'scored_items.csv',index=False)
    meta.to_csv(out/'item_metadata.csv',index=False)
    r.index = r.columns = meta.item_id
    r.to_csv(out/'cor_spearman.csv')
    data[['subjID']].to_csv(out/'participant_ids.csv',index=False)
    # Fresh minimal map runtime is distinct from unavailable historical end-to-end runtime.
    start = time.perf_counter()
    fit_construct_map(ins, data, embedding='pca', bootstrap=0, seed=20261127)
    runtime = time.perf_counter()-start
    provenance = dict(source=str(source), source_sha256=sha(source), n=524, items=49,
        preprocessing_script=str(mod.__file__), selection='AC_fails <= 2', seed=20261127,
        input_already_reverse_scored=False, exported_matrix_already_reverse_scored=True,
        scoring='Instrument.item_values applies min(levels)+max(levels)-raw exactly once for reverse items',
        reverse_items=meta.loc[meta.reverse_keyed,'item_id'].tolist(),
        historical_coordinates=str(historical/'item_coordinates.csv') if historical else None, pc12_max_absolute_difference=delta,
        correlation_max_absolute_difference=rdelta,
        pc34_origin='Computed from the verified identical Spearman matrix; historical exports contain only PC1-PC2',
        config_sha256={str(p):sha(p) for p in configs}, tags_path=str(mod.HERE/'semantic_tags.csv'),
        historical_runtime_seconds=None, historical_runtime_status='Not recorded in located historical outputs; cannot reconstruct from timestamps',
        fresh_bridge_runtime_seconds=runtime, fresh_bridge_scope='fit_construct_map: scoring, Spearman, PCA, clustering, footprints; bootstrap=0; no exports or permutations',
        git_before=subprocess.check_output(['git','-C',str(ROOT),'status','--porcelain'],text=True),
        protected_file_hashes=before)
    assert snapshot() == before
    (out/'provenance.json').write_text(json.dumps(provenance,ensure_ascii=False,indent=2,allow_nan=False),encoding='utf-8')
    print(json.dumps({k:v for k,v in provenance.items() if k!='protected_file_hashes'},ensure_ascii=False,indent=2))

if __name__ == '__main__': main()
