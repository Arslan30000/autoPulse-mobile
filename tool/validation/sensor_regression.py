import argparse
import hashlib
import json
from pathlib import Path
from collections import Counter

import numpy as np
import pandas as pd
from sklearn.compose import TransformedTargetRegressor
from sklearn.ensemble import ExtraTreesRegressor, HistGradientBoostingRegressor, RandomForestRegressor
from sklearn.impute import SimpleImputer
from sklearn.linear_model import HuberRegressor, Ridge
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import PolynomialFeatures, StandardScaler
from sklearn.svm import SVR

targets = {
    '04': ('engine_load', 'pp', 10, 0, 100),
    '05': ('coolant', 'C', 10, -40, 215),
    '06': ('short_trim', 'pp', 10, -100, 99.22),
    '07': ('long_trim', 'pp', 10, -100, 99.22),
    '0B': ('map', 'kPa', 10, 0, 255),
    '0C': ('rpm', 'rpm', 300, 0, 16383.75),
    '0D': ('speed', 'km/h', 10, 0, 255),
    '0F': ('intake', 'C', 10, -40, 215),
    '10': ('maf', 'g/s', 2, 0, 655.35),
    '11': ('throttle', 'pp', 10, 0, 100),
}
cars = {
    'Yaris': ('yaris_full', '2026-11-17', ['2026-11-18','2026-11-23','2026-11-24','2026-11-25']),
    'Fit': ('honda_fit', '2026-11-25', ['2026-11-30','2026-12-03']),
    'Civic': ('honda_civic', '2026-11-29', ['2026-11-30','2026-12-01']),
}

def read_runs(folder):
    drives, duplicates = [], 0
    for path in sorted(Path(folder).glob('*.csv')):
        raw = pd.read_csv(path,dtype={'pid':str},usecols=['pid','value','quality','received_at_utc'])
        if raw.empty:
            continue
        raw['pid'] = raw['pid'].str.upper().str.zfill(2)
        raw['time'] = pd.to_datetime(raw['received_at_utc'],utc=True,format='ISO8601').astype('int64')
        raw = raw.sort_values('time',kind='stable')
        fingerprint = pd.util.hash_pandas_object(raw[['time','pid','value','quality']].sort_values(['time','pid','value','quality']),index=False).to_numpy().tobytes()
        fingerprint = hashlib.sha256(fingerprint).hexdigest()
        if any(fingerprint == d[3] for d in drives):
            duplicates += 1
            continue
        drives.append((int(raw['time'].iloc[0]),int(raw['time'].iloc[-1]),path.name,fingerprint,raw))
    drives.sort(key=lambda drive:drive[0])
    assert all(a[1]<b[0] for a,b in zip(drives,drives[1:])), folder
    return drives, duplicates

def sample(times, values, at):
    if not len(times):
        return np.full(len(at), np.nan)
    j = np.searchsorted(times,at,side='right')-1
    idx=np.maximum(j,0)
    age=at-times[idx]
    return np.where((j>=0)&(age>=0)&(age<5_000_000_000),values[idx],np.nan)

def anchors(raw, pid, start):
    early=raw.loc[raw['pid'].eq(pid)&raw['quality'].eq('valid')&raw['time'].lt(start+30_000_000_000),'value']
    return float(early.iloc[0]) if len(early) else np.nan

def windows(drive, available):
    start,end,file,_,raw=drive
    at=np.arange(start,end+1,5_000_000_000)
    df=pd.DataFrame({'file':file,'index':np.arange(len(at)),'elapsed_min':(at-start)/60e9,
                     'day':pd.Timestamp(start,unit='ns',tz='UTC').date().isoformat()})
    for pid in available:
        signal,_,_,low,high=targets[pid]
        r=raw[raw['pid'].eq(pid)]
        vals=r['value'].where(r['quality'].eq('valid')&r['value'].between(low,high)).to_numpy()
        t=r['time'].to_numpy()
        df[signal]=sample(t,vals,at)
        if signal in ('rpm','speed','throttle'):
            df[signal+'_change']=df[signal]-sample(t,vals,at-5_000_000_000)
    for pid, name in (('05','coolant'),('0F','intake')):
        df['initial_'+name]=anchors(raw,pid,start)
    return df

def features(target, available):
    core=[s for s in ('rpm','speed','throttle') if s!=target]
    fields=core+[s+'_change' for s in core]
    if target in ('coolant','intake'):
        return fields+['elapsed_min','initial_'+target]
    if target in ('map','maf','throttle','rpm','speed','engine_load','short_trim','long_trim'):
        fields+=[s for s in ('coolant','intake') if s in available]
    if target in ('rpm','speed','engine_load','short_trim','long_trim'):
        fields+=[s for s in ('maf','map') if s in available]
    assert target not in fields
    return fields

def groups(frame,target):
    if target=='coolant':
        return np.where(frame['initial_coolant'].le(50),'cold_start','warm_start')
    if target=='intake':
        return np.where(frame['speed'].le(1),'stationary','moving')
    if target=='speed':
        return np.full(len(frame),'all')
    return np.select([frame['speed'].le(1),frame['speed'].ge(80)],['idle','highway'],default='city')

def flagged(index, residual, band, group):
    out=[]
    last=-2
    length=0
    prior=None
    for i,e,b,g in zip(index,residual,band,group,strict=True):
        key=(g, bool(e>0))
        if not np.isfinite(e) or not np.isfinite(b) or abs(e)<=b:
            length=0
        else:
            length=length+1 if last+1==i and key==prior else 1
            if length==3:
                out.append([int(i)-2,int(i),int(i)])
            if length>3:
                out[-1][1]=int(i)
        last,prior=i,key
    return out

def case_set(stack, target, scale, low, high, intake_leak_cases):
    t=stack['index'].to_numpy()
    values=stack[target].to_numpy()
    for offset in (120,600,900):
        mask=(t*5>=offset)&(t*5<offset+60)
        if t[-1]*5<offset+60 or np.sum(mask&np.isfinite(values))<3:
            continue
        for sign in (-1,1):
            injected=values.copy()
            injected[mask]+=sign*scale
            if np.nanmin(injected[mask])<low or np.nanmax(injected[mask])>high:
                continue
            yield 'generic_bias',f'{sign*scale:+g}',mask,injected
    if target=='coolant' and stack['initial_coolant'].iloc[0]<=50 and np.nanmax(values)>=80:
        start=stack['initial_coolant'].iloc[0]
        mask=(t>=12)&(values>start)
        for delta in (10,20):
            injected=values.copy()
            injected[mask]-=delta*np.clip((values[mask]-start)/(80-start),0,1)
            yield 'slow_warmup',f'{delta} C deficit',mask,injected
    if target=='map':
        for offset in (120,600,900):
            mask=(t*5>=offset)&(t*5<offset+60)
            if t[-1]*5<offset+60 or np.sum(mask&np.isfinite(values))<3:
                continue
            for factor in (.90,1.10):
                injected=values.copy()
                injected[mask]*=factor
                if np.nanmax(injected[mask])<=110:
                    yield 'map_bias',f'{factor:.2f}x',mask,injected
        # Reuse the same Civic idle interval and measured-curve-inspired MAP
        # changes from the previous coupled MAP/load fault replay.
        if intake_leak_cases is None:
            return
        prior = intake_leak_cases
        prior=prior.loc[prior['vehicle'].eq('honda-civic')&prior['session'].eq(stack['file'].iloc[0])&prior['scenario'].eq('intake_leak_proxy')]
        for severity, bout in prior.groupby('severity'):
            at=int(severity.rsplit(' ',1)[-1].removesuffix('s'))//5
            mask=(t>=at)&(t<at+len(bout))
            assert mask.sum()==len(bout)
            if not np.allclose(values[mask],bout['original_map_kpa'].to_numpy(),equal_nan=True):
                raise ValueError('The archived intake-leak case does not align with the current replay')
            injected=values.copy()
            injected[mask]=bout['synthetic_map_kpa'].to_numpy()
            yield 'intake_leak_proxy',severity,mask,injected

def possible_streak(index, group, allowed):
    last=-2
    count=0
    prev=None
    for i,g,ok in zip(index,group,allowed,strict=True):
        count=(count+1 if i==last+1 and g==prev else 1) if ok else 0
        if count>=3:
            return True
        last,prev=i,g
    return False


MODEL_NAMES = (
    'ridge', 'boosted', 'polynomial-ridge', 'random-forest',
    'xgboost', 'extra-trees', 'svr', 'huber',
)


def build_model(name):
    if name == 'ridge':
        return make_pipeline(SimpleImputer(strategy='median'), StandardScaler(), Ridge(alpha=.2))
    if name == 'boosted':
        return HistGradientBoostingRegressor(
            loss='absolute_error', max_iter=120, max_leaf_nodes=15,
            min_samples_leaf=25, l2_regularization=1, early_stopping=False, random_state=0,
        )
    if name == 'polynomial-ridge':
        return make_pipeline(
            SimpleImputer(strategy='median'), StandardScaler(),
            PolynomialFeatures(degree=2, include_bias=False),
            Ridge(alpha=10),
        )
    if name == 'random-forest':
        return make_pipeline(
            SimpleImputer(strategy='median'),
            RandomForestRegressor(n_estimators=180, max_depth=14, min_samples_leaf=10,
                                  random_state=0, n_jobs=2),
        )
    if name == 'extra-trees':
        return make_pipeline(
            SimpleImputer(strategy='median'),
            ExtraTreesRegressor(n_estimators=180, max_depth=18, min_samples_leaf=6,
                                random_state=0, n_jobs=2),
        )
    if name == 'xgboost':
        from xgboost import XGBRegressor

        return XGBRegressor(
            objective='reg:absoluteerror', tree_method='hist',
            n_estimators=160, max_depth=4, learning_rate=.05,
            min_child_weight=12, reg_lambda=2, subsample=.9,
            colsample_bytree=.9, random_state=0, n_jobs=2,
        )
    if name == 'svr':
        estimator = SVR(kernel='rbf', C=10, epsilon=.1)
    elif name == 'huber':
        estimator = HuberRegressor(epsilon=1.35, max_iter=1000)
    else:
        raise ValueError(f'Unknown model: {name}')
    return TransformedTargetRegressor(
        regressor=make_pipeline(SimpleImputer(strategy='median'), StandardScaler(), estimator),
        transformer=StandardScaler(),
    )


def main():
    parser = argparse.ArgumentParser(description='Evaluate per-vehicle sensor regressors on held-out recording dates.')
    parser.add_argument('--yaris-full', type=Path, required=True)
    parser.add_argument('--honda-fit', type=Path, required=True)
    parser.add_argument('--honda-civic', type=Path, required=True)
    parser.add_argument('--model', choices=MODEL_NAMES, required=True)
    parser.add_argument('--intake-leak-cases', type=Path, help='Optional CSV of earlier paired Civic intake-leak windows.')
    parser.add_argument('--out', type=Path, required=True)
    args = parser.parse_args()
    out = args.out
    out.mkdir(parents=True, exist_ok=True)
    intake_leak_cases = pd.read_csv(args.intake_leak_cases) if args.intake_leak_cases else None
    for folder in (args.yaris_full, args.honda_fit, args.honda_civic):
        if not any(folder.glob('*.csv')):
            parser.error(f'No CSV recordings in {folder}')

    report, summary, case_details = {}, [], []
    for car,(folder,check_day,test_days) in cars.items():
        drives,duplicates=read_runs(getattr(args, folder))
        counts=Counter()
        for *_,raw in drives:
            counts.update(raw.loc[raw['quality'].eq('valid'),'pid'])
        available=[pid for pid in targets if counts[pid]]
        names={targets[p][0] for p in available}
        frame=pd.concat([windows(d,available) for d in drives],ignore_index=True)
        fit=frame['day'].lt(check_day)
        check=frame['day'].eq(check_day)
        test=frame['day'].isin(test_days)
        assert fit.any() and check.any() and test.any()
        assert not (fit&test).any() and not (check&test).any()
        report[car]={'valid_pids':dict(counts),'duplicates':duplicates,
                     'checking_day':check_day,'test_days':test_days,'test_drives':int(frame.loc[test,'file'].nunique()),'signals':{}}
        for pid in available:
            target,unit,bias,low,high=targets[pid]
            x=features(target,names)
            core=[s for s in ('rpm','speed','throttle') if s!=target]
            valid=frame[target].notna() & frame[core].notna().all(axis=1)
            if target in ('coolant','intake'):
                valid &= frame['initial_'+target].notna() & frame['index'].ge(12)
            subframe=frame.loc[valid].copy()
            train=subframe.loc[fit[valid]]
            calibration=subframe.loc[check[valid]].copy()
            validation=subframe.loc[test[valid]].copy()
            result={'car':car,'signal':target,'unit':unit,'fit_windows':len(train),'checking_windows':len(calibration),
                    'test_windows':len(validation),'total_test_windows':int(test.sum()),'features':x}
            assert set(train['file']).isdisjoint(validation['file'])
            if min(len(train),len(calibration),len(validation))<30:
                report[car]['signals'][target]={**result,'status':'insufficient'}
                continue
            model = build_model(args.model).fit(train[x], train[target])
            validation['group']=groups(validation,target)
            validation['pred']=model.predict(validation[x])
            calibration['group']=groups(calibration,target)
            calibration['abs_error']=(calibration[target]-model.predict(calibration[x])).abs()
            cutoff={g:float(max(.01,np.quantile(r['abs_error'],.99,method='inverted_cdf')))
                    for g,r in calibration.groupby('group') if len(r)>=30}
            validation['band']=validation['group'].map(cutoff)
            residual=validation[target]-validation['pred']
            tested=[]
            controls=0
            assessable=validation['band'].notna().sum()
            for file, full_drive in frame.loc[test].groupby('file',sort=False):
                tall=full_drive.copy()
                usable=validation.loc[validation['file'].eq(file)].set_index('index')
                idx=tall['index'].to_numpy()
                pred=tall['index'].map(usable['pred']).to_numpy()
                band=tall['index'].map(usable['band']).to_numpy()
                g=groups(tall,target)
                actual=tall[target].to_numpy()
                normal=flagged(idx,actual-pred,band,g)
                controls+=len(normal)
                for scenario,magnitude,mask,altered in case_set(tall,target,bias,low,high,intake_leak_cases):
                    start=int(idx[mask].min())
                    end=int(idx[mask].max())
                    capable=possible_streak(idx,g,mask&np.isfinite(band)&np.isfinite(pred)&np.isfinite(altered))
                    alert=flagged(idx,altered-pred,band,g)
                    control_overlap=any(first<=end and last>=start for first,last,_ in normal)
                    injected_hit=any(first>=start and detected<=end+1 for first,_,detected in alert)
                    credit=capable and not control_overlap and injected_hit
                    scored=mask & np.isfinite(band) & np.isfinite(pred) & np.isfinite(actual) & np.isfinite(altered)
                    tested.append({'car':car,'signal':target,'scenario':scenario,'magnitude':magnitude,
                                  'day':tall['day'].iloc[0],'start_s':start*5,'scorable':bool(capable),'detected':bool(credit),
                                  'control_overlap':control_overlap,'injected_hit':injected_hit,'assessed_windows':int(scored.sum()),
                                  'median_clean_residual':float(np.median((actual-pred)[scored])) if scored.any() else None,
                                  'median_modified_residual':float(np.median((altered-pred)[scored])) if scored.any() else None})
            generic=[c for c in tested if c['scenario']=='generic_bias']
            details={**result,'threshold_by_context':cutoff,'mae':float(residual.abs().mean()),
                     'rmse':float(np.sqrt((residual**2).mean())),'assessable_windows':int(assessable),
                     'untouched_alerts':controls,'bias_size':bias,'bias_cases':len(generic),
                     'bias_scorable':sum(c['scorable'] for c in generic),'bias_detected':sum(c['detected'] for c in generic)}
            summary.append(details)
            case_details.extend(tested)
            report[car]['signals'][target]=details
    pd.DataFrame(summary).drop(columns=['threshold_by_context','features']).to_csv(out/'summary.csv',index=False)
    pd.DataFrame(case_details).to_csv(out/'cases.csv',index=False)
    (out/'results.json').write_text(json.dumps(report,indent=2,allow_nan=False)+'\n')
    print(pd.DataFrame(summary)[['car','signal','unit','mae','rmse','assessable_windows','total_test_windows','untouched_alerts','bias_detected','bias_scorable','bias_cases']].round(2).to_string(index=False))
    print(pd.DataFrame(case_details).query("scenario != 'generic_bias'").to_string(index=False))


if __name__ == '__main__':
    main()
