#!/usr/bin/env python3
"""Inspect a MindTheGapps (or any GApps) flashable zip on your PC and write a small report to review or upload.

  hypergsm-mtg-report.py MindTheGapps-16.0.0-arm64-YYYYMMDD_HHMMSS.zip [--out mtg-report]

Writes into the output folder:
  report.json   zip SHA-256, every entry (path, size, SHA-256), APK facts (package, versionCode, split, signer
                certificate, requested permissions), APEX facts, and which allowlist covers which permission
  report.md     the same, readable
  files/        every .xml file from the zip (permission, sysconfig, default-permissions), unchanged
Optional: --protection FILE, the output of `adb shell pm list permissions -f` (or `-g -f`) from the target phone. With it the
report names the requested permissions that are privileged on THAT ROM and that no allowlist in the zip covers. Those are
the ones that can stop a strict ROM from booting.
Zip the output folder and send it; it is small even when the GApps zip is large. Nothing is modified or installed.
Certificates are extracted from the signing block (signature not proven; use apksigner for that).
"""
import argparse, hashlib, importlib.util, io, json, os, re, struct, sys, zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location('hgm', os.path.join(HERE, 'hypergsm-manifest.py'))
hgm = importlib.util.module_from_spec(spec); spec.loader.exec_module(hgm)

def sha_bytes(b): return hashlib.sha256(b).hexdigest()

def apex_info(data):
    """name and version from apex_manifest.pb (protobuf: field 1 = name, field 2 = version) and the key identity."""
    z = zipfile.ZipFile(io.BytesIO(data)); out = {}
    if 'apex_manifest.pb' in z.namelist():
        b = z.read('apex_manifest.pb'); i = 0
        while i < len(b):
            tag = b[i]; i += 1; field, wt = tag >> 3, tag & 7
            if wt == 2:
                n = b[i]; i += 1
                if field == 1: out['name'] = b[i:i + n].decode('utf-8', 'replace')
                i += n
            elif wt == 0:
                v, sh = 0, 0
                while True:
                    c = b[i]; i += 1; v |= (c & 0x7f) << sh; sh += 7
                    if not c & 0x80: break
                if field == 2: out['version'] = v
            else:
                break
    if 'apex_pubkey' in z.namelist():
        out['pubkey_sha256'] = sha_bytes(z.read('apex_pubkey'))
    out['members'] = len(z.namelist())
    return out

def parse_allowlist(xml_bytes):
    """{package: set(permissions)} from privapp-permissions XML."""
    import xml.etree.ElementTree as ET
    out = {}
    try:
        root = ET.fromstring(xml_bytes)
    except ET.ParseError:
        return out
    for pp in root.iter('privapp-permissions'):
        out.setdefault(pp.get('package'), set()).update(p.get('name') for p in pp.findall('permission'))
    return out

def parse_protection(text):
    """{permission: protectionLevel} from `pm list permissions -f` output."""
    out, cur = {}, None
    for line in text.splitlines():
        m = re.match(r'^\s*\+?\s*permission:(\S+)', line)
        if m:
            cur = m.group(1); continue
        m = re.match(r'^\s*protectionLevel:(\S+)', line)
        if m and cur:
            out[cur] = m.group(1); cur = None
    return out

def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('zip'); ap.add_argument('--out', default='mtg-report'); ap.add_argument('--protection')
    a = ap.parse_args()
    os.makedirs(os.path.join(a.out, 'files'), exist_ok=True)
    zsha = hashlib.sha256()
    with open(a.zip, 'rb') as f:
        for chunk in iter(lambda: f.read(1 << 20), b''):
            zsha.update(chunk)
    rep = {'zip': {'name': os.path.basename(a.zip), 'size': os.path.getsize(a.zip), 'sha256': zsha.hexdigest()},
           'entries': [], 'apks': [], 'apex': [], 'nested_archives': [], 'xml': [], 'allowlists': {}}
    allow = {}
    z = zipfile.ZipFile(a.zip)
    for info in sorted(z.infolist(), key=lambda i: i.filename):
        if info.is_dir():
            continue
        data = z.read(info.filename); path = info.filename
        rep['entries'].append({'path': path, 'size': len(data), 'sha256': sha_bytes(data)})
        low = path.lower()
        if low.endswith('.apk'):
            tmp = io.BytesIO(data); rec = {'path': path}
            try:
                import zipfile as zf
                zz = zf.ZipFile(tmp)
                for name, attrs in hgm.axml_elements(zz.read('AndroidManifest.xml')):
                    rec.update({k: attrs[k] for k in ('package', 'versionCode', 'versionName', 'split') if k in attrs}); break
                perms, seen = [], set()
                for name, attrs in hgm.axml_elements(zz.read('AndroidManifest.xml')):
                    if name.startswith('uses-permission') and attrs.get('name') and attrs['name'] not in seen:
                        seen.add(attrs['name']); perms.append(attrs['name'])
                rec['permissions'] = perms
            except Exception as e:
                rec['error'] = 'manifest: %s' % e
            try:
                tmpf = os.path.join(a.out, '.tmp.apk'); open(tmpf, 'wb').write(data)
                rec['cert_sha256'] = hgm.parser_certs(tmpf); os.remove(tmpf)
            except Exception as e:
                rec['cert_error'] = str(e)
            rep['apks'].append(rec)
        elif low.endswith(('.apex', '.capex')):
            try:
                rec = apex_info(data)
            except Exception as e:
                rec = {'error': str(e)}
            rec['path'] = path; rep['apex'].append(rec)
        elif low.endswith(('.tar', '.tar.gz', '.tar.xz', '.tgz', '.7z', '.xz', '.zip', '.br', '.dat', '.img')):
            rep['nested_archives'].append(path)
        if low.endswith('.xml'):
            dest = os.path.join(a.out, 'files', path.replace('/', '__'))
            open(dest, 'wb').write(data); rep['xml'].append(path)
            for pkg, perms in parse_allowlist(data).items():
                allow.setdefault(pkg, {}).setdefault(path, set()).update(perms)
    rep['allowlists'] = {pkg: {f: sorted(p) for f, p in files.items()} for pkg, files in allow.items()}
    # for every APK: requested permissions that no allowlist in this zip mentions for that package
    for rec in rep['apks']:
        covered = set()
        for perms in allow.get(rec.get('package'), {}).values():
            covered |= perms
        rec['allowlisted'] = sorted(covered)
        rec['requested_not_allowlisted'] = [p for p in rec.get('permissions', []) if p not in covered and not p.startswith(('com.google.', 'com.android.vending.'))]
    if a.protection:
        prot = parse_protection(open(a.protection, errors='replace').read())
        rep['protection_levels_read'] = len(prot)
        for rec in rep['apks']:
            cov = set(rec.get('allowlisted', []))
            rec['privileged_not_allowlisted'] = [p for p in rec.get('permissions', []) if 'privileged' in prot.get(p, '') and p not in cov]
            rec['unknown_to_rom'] = [p for p in rec.get('permissions', []) if p not in prot and p.startswith('android.permission.')]
    json.dump(rep, open(os.path.join(a.out, 'report.json'), 'w'), indent=1)
    md = ['# %s' % rep['zip']['name'], '', 'SHA-256 `%s`, %d bytes' % (rep['zip']['sha256'], rep['zip']['size']), '',
          '## APKs', '', '| path | package | versionCode | split | certificate | requested | allowlisted | requested but not allowlisted |', '|---|---|---|---|---|---|---|---|']
    for r in rep['apks']:
        md.append('| %s | %s | %s | %s | %s | %d | %d | %s |' % (r['path'], r.get('package', r.get('error', '?')), r.get('versionCode', ''), r.get('split', ''),
                  ','.join(c[:12] for c in r.get('cert_sha256', [])) or r.get('cert_error', ''), len(r.get('permissions', [])),
                  len(r.get('allowlisted', [])), len(r.get('requested_not_allowlisted', []))))
    if a.protection:
        md += ['', '## Privileged permissions on this ROM that no allowlist in the zip covers', '']
        for r in rep['apks']:
            md.append('- %s: %s' % (r.get('package', r['path']), ', '.join(r.get('privileged_not_allowlisted', [])) or 'none'))
    md += ['', '## APEX', ''] + ['- %s: %s' % (x['path'], {k: v for k, v in x.items() if k != 'path'}) for x in rep['apex']]
    md += ['', '## Nested archives (not opened)', ''] + ['- %s' % n for n in rep['nested_archives']]
    md += ['', '## XML files (copied to files/)', ''] + ['- %s' % n for n in rep['xml']]
    md += ['', '## Allowlists', ''] + ['- %s: %s' % (pkg, {f: len(p) for f, p in files.items()}) for pkg, files in rep['allowlists'].items()]
    open(os.path.join(a.out, 'report.md'), 'w').write('\n'.join(md) + '\n')
    print('%d entries, %d APK(s), %d APEX, %d XML. Report in %s/' % (len(rep['entries']), len(rep['apks']), len(rep['apex']), len(rep['xml']), a.out))

if __name__ == '__main__':
    main()
