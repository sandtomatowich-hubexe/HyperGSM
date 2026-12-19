#!/usr/bin/env python3
"""HyperGSM manifest tool (maintainers only; runs on a PC, never on the device).

  add          add or replace a build (APK) of a package, with SHA-256, size and signing-certificate pin
  add-config   add a build made only of permission/sysconfig files (kind "config")
  pin          select (pin) the exact versionCode that devices may deploy
  verify-cert  print the signing-certificate SHA-256 of APK files
  check        re-hash a directory of downloaded files against the manifest (reproducibility check)
  inspect      print package name, versionCode, split and signer certificate read from APK files
  trust        record independent trusted signing certificates per package (trusted-certs.json)
  sources      regenerate docs/SOURCES.md (source, version, license, redistribution, verification) from the manifests
  validate     strict consistency check of manifest.json, apps.json, profiles and config files (--release = provenance required)

Nothing here downloads anything. Devices only deploy builds that are fully pinned in a manifest.
Certificate pins come from `apksigner` when it is installed (authoritative). Without it the signing block is
parsed, which extracts the certificate but does not prove the signature; that needs --allow-parser-only.
"""
import argparse, hashlib, json, os, re, shutil, struct, subprocess, sys

SAFE_NAME = re.compile(r'^[A-Za-z0-9][A-Za-z0-9._+-]*$')
SAFE_REL = re.compile(r'^[A-Za-z0-9._+/-]+$')
HEX64 = re.compile(r'^[0-9a-f]{64}$')
PERM = re.compile(r'^[A-Za-z0-9_.]+$')
PARTS = ('system', 'product', 'system_ext')

def sha256_file(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for chunk in iter(lambda: f.read(1 << 20), b''):
            h.update(chunk)
    return h.hexdigest()

def load(path):
    with open(path) as f:
        return json.load(f)

def save(path, data):
    with open(path, 'w') as f:
        json.dump(data, f, indent=2)
        f.write('\n')

# ---- signing certificate extraction ---------------------------------------------------------------
def _u32(b, o): return struct.unpack_from('<I', b, o)[0]
def _u64(b, o): return struct.unpack_from('<Q', b, o)[0]

def _signers(val):
    out, slen, p = [], _u32(val, 0), 4
    end = 4 + slen
    while p < end:
        ln = _u32(val, p); signer = val[p + 4:p + 4 + ln]; p += 4 + ln
        sdl = _u32(signer, 0); sd = signer[4:4 + sdl]
        q = 4 + _u32(sd, 0)                      # skip digests
        cl = _u32(sd, q); q += 4; cend = q + cl  # certificates
        while q < cend:
            c = _u32(sd, q); out.append(sd[q + 4:q + 4 + c]); q += 4 + c
    return out

def parser_certs(path):
    """SHA-256 of the signer certificates found in the APK Signing Block (v2/v3). Does not verify signatures."""
    data = open(path, 'rb').read()
    i = data.rfind(b'PK\x05\x06')
    if i < 0:
        raise ValueError('not a zip file')
    cd = _u32(data, i + 16)
    if data[cd - 16:cd] != b'APK Sig Block 42':
        raise ValueError('no APK Signing Block (v1-only signature): use apksigner')
    size = _u64(data, cd - 24); start = cd - size - 8
    if _u64(data, start) != size:
        raise ValueError('corrupt signing block')
    pos, end, certs = start + 8, cd - 24, []
    while pos < end:
        plen = _u64(data, pos); pid = _u32(data, pos + 8)
        if pid in (0x7109871a, 0xf05368c0, 0x1b93ad61):
            certs += _signers(data[pos + 12:pos + 8 + plen])
        pos += 8 + plen
    if not certs:
        raise ValueError('no v2/v3 signer found')
    return sorted({hashlib.sha256(c).hexdigest() for c in certs})

def apksigner_certs(path):
    exe = shutil.which('apksigner')
    if not exe:
        return None
    r = subprocess.run([exe, 'verify', '--print-certs', path], capture_output=True, text=True)
    if r.returncode != 0:
        raise ValueError('apksigner rejected %s: %s' % (path, r.stderr.strip() or r.stdout.strip()))
    found = re.findall(r'certificate SHA-256 digest: ([0-9a-fA-F]{64})', r.stdout)
    if not found:
        raise ValueError('apksigner printed no certificate digest')
    return sorted({f.lower() for f in found})

def cert_of(paths, allow_parser_only):
    """One certificate shared by every APK of a build -> (sha256, method)."""
    seen, method = set(), None
    for p in paths:
        if not p.endswith('.apk'):
            continue
        c = apksigner_certs(p)
        m = 'apksigner'
        if c is None:
            if not allow_parser_only:
                sys.exit('apksigner is not installed. Install the Android build-tools, or pass --allow-parser-only '
                         '(extracts the certificate but does not prove the signature).')
            c, m = parser_certs(p), 'parser (signature not proven)'
        if len(c) != 1:
            sys.exit('%s has %d signer certificates; refusing to pin' % (p, len(c)))
        seen.add(c[0]); method = m if method in (None, m) else 'mixed'
    if len(seen) != 1:
        sys.exit('APK files of one build must share exactly one signing certificate (found %d)' % len(seen))
    return seen.pop(), method

# ---- APK manifest facts (independent of the on-device parser) --------------------------------------
def axml_elements(data):
    """Yield (element name, {attribute: value}) for every start element of a binary AndroidManifest.xml."""
    if _u16(data, 0) != 3:
        raise ValueError('not a binary AndroidManifest.xml')
    pos, sp = 8, None
    def string(i):
        if i == 0xffffffff or i >= cnt:
            return ''
        p = sp + ss + _u32(data, sp + sph + 4 * i)
        if utf8:
            l = data[p]; p += 2 if l & 0x80 else 1
            bl = data[p]
            if bl & 0x80:
                bl = ((bl & 0x7f) << 8) | data[p + 1]; p += 2
            else:
                p += 1
            return data[p:p + bl].decode('utf-8', 'replace')
        l = _u16(data, p); p += 2
        if l & 0x8000:
            l = ((l & 0x7fff) << 16) | _u16(data, p); p += 2
        return data[p:p + 2 * l].decode('utf-16-le', 'replace')
    while pos + 8 <= len(data):
        t, size = _u16(data, pos), _u32(data, pos + 4)
        if size < 8:
            raise ValueError('corrupt chunk')
        if t == 1 and sp is None:
            sp, sph, cnt, fl, ss = pos, _u16(data, pos + 2), _u32(data, pos + 8), _u32(data, pos + 16), _u32(data, pos + 20)
            utf8 = bool(fl & 0x100)
        elif t == 0x102:
            if sp is None:
                raise ValueError('element before string pool')
            name = string(_u32(data, pos + 20))
            a0, asz, ac = _u16(data, pos + 24), _u16(data, pos + 26), _u16(data, pos + 28)
            attrs = {}
            for k in range(ac):
                a = pos + 16 + a0 + k * asz
                an, raw, dat, vt = string(_u32(data, a + 4)), _u32(data, a + 8), _u32(data, a + 16), data[a + 15]
                attrs[an] = dat if vt == 0x10 else string(raw)
            yield name, attrs
        pos += size

def apk_info(path):
    """package, versionCode, versionName, split read from the binary AndroidManifest.xml inside an APK."""
    import zipfile
    data = zipfile.ZipFile(path).read('AndroidManifest.xml')
    for name, attrs in axml_elements(data):
        if name != 'manifest':
            raise ValueError('first element is not <manifest>')
        return {k: attrs[k] for k in ('package', 'versionCode', 'versionName', 'split') if k in attrs}
    raise ValueError('no <manifest> element')

def apk_permissions(path):
    """Permissions an APK requests (uses-permission), in manifest order, without duplicates."""
    import zipfile
    data = zipfile.ZipFile(path).read('AndroidManifest.xml')
    seen, out = set(), []
    for name, attrs in axml_elements(data):
        if name in ('uses-permission', 'uses-permission-sdk-23', 'uses-permission-sdk-m') and attrs.get('name') and attrs['name'] not in seen:
            seen.add(attrs['name']); out.append(attrs['name'])
    return out

def _u16(b, o): return struct.unpack_from('<H', b, o)[0]

REDIST = ('permitted', 'link-only', 'not-permitted', 'unknown')

def provenance_from(a, bundled=False):
    """Where a file came from and under what terms it may be shipped. Required for every build that is added.
    bundled=True: the file is shipped inside the module zip itself, which is redistribution."""
    if bundled:
        if a.redistribution != 'permitted':
            sys.exit('config files are shipped inside the module zip, which is redistribution. The terms say "%s": '
                     'do not bundle this file; ask the user to supply it, or get permission first.' % a.redistribution)
    elif a.redistribution != 'permitted' and a.url_base:
        sys.exit('redistribution is "%s": this build must not carry download URLs. Use --import-only (the device reads it '
                 'from the import folder).' % a.redistribution)
    if not bundled and a.redistribution == 'permitted' and not a.url_base and not a.import_only:
        sys.exit('redistribution is "permitted": give --url-base, or choose --import-only')
    prov = {'source_name': a.source_name, 'source_url': a.source_url, 'retrieved': a.retrieved,
            'license': a.license, 'redistribution': a.redistribution}
    for k, f in (('license_url', 'license_url'), ('redistribution_note', 'redistribution_note'), ('verified_by', 'verified_by')):
        if getattr(a, f):
            prov[k] = getattr(a, f)
    return prov

def add_prov_args(s):
    s.add_argument('--source-name', required=True, help='who published the file, e.g. "MindTheGapps" or "Google (via APKMirror)"')
    s.add_argument('--source-url', required=True, help='exact page or file the build was taken from')
    s.add_argument('--retrieved', required=True, help='retrieval date, YYYY-MM-DD')
    s.add_argument('--license', required=True, help='license or terms the file is under, e.g. "Apache-2.0" or "Google proprietary"')
    s.add_argument('--redistribution', required=True, choices=REDIST)
    s.add_argument('--license-url'); s.add_argument('--redistribution-note'); s.add_argument('--verified-by')
    s.add_argument('--import-only', action='store_true', help='no download URLs: the file is supplied through the import folder')

# ---- commands -------------------------------------------------------------------------------------
def find_pkg(m, pid):
    pkg = next((p for p in m['packages'] if p['id'] == pid), None)
    if pkg is None:
        sys.exit('unknown package id: %s' % pid)
    return pkg

def cmd_add(a):
    m = load(a.manifest); pkg = find_pkg(m, a.id)
    if a.package_name != pkg.get('package'):
        sys.exit('--package-name %s does not match manifest package %s' % (a.package_name, pkg.get('package')))
    files, paths, bases = [], [], 0
    for spec in a.file:
        path, _, rest = spec.partition(':')
        role, _, split = rest.partition(':')
        name = os.path.basename(path)
        if not SAFE_NAME.match(name):
            sys.exit('unsafe file name: %s' % name)
        f = {'name': name, 'sha256': sha256_file(path), 'size': os.path.getsize(path),
             'urls': [b.rstrip('/') + '/' + name for b in (a.url_base or [])]}
        if role:
            if role not in ('base', 'split'):
                sys.exit('role must be base or split')
            f['role'] = role; bases += role == 'base'
            if split:
                f['split'] = split
        files.append(f); paths.append(path)
    if any('role' in f for f in files) and bases != 1:
        sys.exit('a split set needs exactly one base file (use path:base)')
    prov = provenance_from(a)
    if a.type == 'apk':
        for path in paths:
            if not path.endswith('.apk'):
                continue
            try:
                info = apk_info(path)
            except Exception as e:
                sys.exit('%s: cannot read the APK manifest (%s)' % (path, e))
            if info.get('package') != a.package_name:
                sys.exit('%s: the APK declares package %s, not %s' % (path, info.get('package'), a.package_name))
            if info.get('versionCode') != a.vcode:
                sys.exit('%s: the APK declares versionCode %s, not %s' % (path, info.get('versionCode'), a.vcode))
    var = {'version': a.version, 'versionCode': a.vcode, 'package': a.package_name, 'type': a.type,
           'abi': a.abi or [], 'min_sdk': a.min_sdk, 'files': files, 'provenance': prov}
    if a.import_only or not a.url_base:
        var['import_only'] = True
    for k in ('max_sdk', 'target_sdk', 'dpi'):
        if getattr(a, k) is not None:
            var[k] = getattr(a, k)
    if a.splits_required:
        var['splits_required'] = a.splits_required
    if a.type == 'apex':
        var['unsupported'] = 'APEX deployment is not supported'
    elif a.cert_sha256 and not a.verify_cert:
        sys.exit('--cert-sha256 alone is not accepted: add --verify-cert so the tool checks it against the files')
    else:
        cert, how = cert_of(paths, a.allow_parser_only)
        if a.cert_sha256 and a.cert_sha256.lower() != cert:
            sys.exit('certificate mismatch: files carry %s, you pinned %s' % (cert, a.cert_sha256.lower()))
        var['cert_sha256'] = cert; var['cert_verified_by'] = how
    pkg['variants'] = [v for v in pkg.get('variants', [])
                       if not (v['versionCode'] == a.vcode and v.get('abi') == var['abi'])] + [var]
    if a.select:
        pkg['selected'] = a.vcode
    m['schema'] = 2; m['revision'] = int(m.get('revision', 0)) + 1
    save(a.manifest, m)
    print('%s %s (%s): %d file(s), cert %s [%s], revision %d' %
          (a.id, a.version, a.vcode, len(files), var.get('cert_sha256', '-')[:16], var.get('cert_verified_by', '-'), m['revision']))

def cmd_add_config(a):
    m = load(a.manifest); pkg = find_pkg(m, a.id)
    if pkg.get('kind') != 'config':
        sys.exit('%s is not a config package' % a.id)
    fdir = os.path.join(os.path.dirname(os.path.abspath(a.manifest)), 'files')
    os.makedirs(fdir, exist_ok=True)
    etc = []
    for spec in a.etc:
        src, _, dst = spec.partition(':')
        name = os.path.basename(src)
        if not SAFE_NAME.match(name) or not dst:
            sys.exit('bad --etc entry: %s (use SRCFILE:DESTINATION)' % spec)
        shutil.copyfile(src, os.path.join(fdir, name))
        etc.append({'src': name, 'dst': dst, 'sha256': sha256_file(src)})
    a.url_base = None
    prov = provenance_from(a, bundled=True)
    var = {'version': a.version, 'versionCode': a.vcode, 'type': 'config', 'min_sdk': a.min_sdk, 'etc': etc, 'provenance': prov}
    if a.max_sdk is not None:
        var['max_sdk'] = a.max_sdk
    pkg['variants'] = [v for v in pkg.get('variants', []) if v['versionCode'] != a.vcode] + [var]
    if a.select:
        pkg['selected'] = a.vcode
    m['schema'] = 2; m['revision'] = int(m.get('revision', 0)) + 1
    save(a.manifest, m)
    print('%s %s: %d config file(s), revision %d' % (a.id, a.version, len(etc), m['revision']))

def cmd_pin(a):
    m = load(a.manifest); pkg = find_pkg(m, a.id)
    if not any(v['versionCode'] == a.vcode for v in pkg.get('variants', [])):
        sys.exit('%s has no build with versionCode %s' % (a.id, a.vcode))
    pkg['selected'] = a.vcode
    m['revision'] = int(m.get('revision', 0)) + 1
    save(a.manifest, m)
    print('%s pinned to %s, revision %d' % (a.id, a.vcode, m['revision']))

def cmd_verify_cert(a):
    for p in a.files:
        c = apksigner_certs(p)
        how = 'apksigner'
        if c is None:
            c, how = parser_certs(p), 'parser (signature not proven)'
        print('%s  %s  [%s]' % (p, ','.join(c), how))

def cmd_check(a):
    bad = 0
    for p in load(a.manifest).get('packages', []):
        for v in p.get('variants', []):
            for f in v.get('files', []):
                path = os.path.join(a.dir, f['name'])
                if not os.path.exists(path):
                    print('MISSING  %s/%s %s' % (p['id'], v['version'], f['name'])); continue
                ok = sha256_file(path) == f['sha256'] and os.path.getsize(path) == f['size']
                print('%-8s %s/%s %s' % ('OK' if ok else 'CHANGED', p['id'], v['version'], f['name']))
                bad += not ok
    sys.exit(1 if bad else 0)

def cmd_inspect(a):
    for p in a.files:
        try:
            info = apk_info(p)
        except Exception as e:
            info = {'error': str(e)}
        c = apksigner_certs(p)
        how = 'apksigner'
        if c is None:
            try:
                c, how = parser_certs(p), 'parser (signature not proven)'
            except Exception as e:
                c, how = ['error: %s' % e], '-'
        print('%s\n  %s\n  cert %s [%s]' % (p, ' '.join('%s=%s' % kv for kv in sorted(info.items())), ','.join(c), how))

def cmd_trust(a):
    path = os.path.join(os.path.dirname(os.path.abspath(a.manifest)), 'trusted-certs.json')
    t = load(path) if os.path.exists(path) else {'schema': 1, 'revision': 0, 'certs': []}
    if not HEX64.match(a.sha256.lower()):
        sys.exit('--sha256 must be 64 hex characters')
    entry = next((e for e in t['certs'] if e['package'] == a.package), None)
    if entry is None:
        entry = {'package': a.package, 'sha256': [], 'source': a.source}
        t['certs'].append(entry)
    if a.sha256.lower() not in entry['sha256']:
        entry['sha256'].append(a.sha256.lower())
    entry['source'] = a.source
    t['revision'] = int(t.get('revision', 0)) + 1
    save(path, t)
    print('trusted %s for %s' % (a.sha256.lower()[:16], a.package))

def cmd_sources(a):
    base = os.path.dirname(os.path.abspath(a.manifest))
    rows = []
    for n in ('manifest.json', 'apps.json'):
        p = os.path.join(base, n)
        if os.path.exists(p):
            for pkg in load(p).get('packages', []):
                for v in pkg.get('variants', []):
                    rows.append((pkg, v, n))
    out = ['# Package sources and verification data', '',
           'Generated by `tools/hypergsm-manifest.py sources`. Do not edit by hand.', '']
    if not rows:
        out += ['No builds are listed yet.', '']
    for pkg, v, n in rows:
        pr = v.get('provenance', {})
        out += ['## %s %s (versionCode %s)' % (pkg['name'], v.get('version'), v.get('versionCode')), '',
                '| Field | Value |', '|---|---|',
                '| Package | `%s` |' % pkg.get('package', '-'), '| Manifest | %s, package id `%s`, pinned: %s |' % (n, pkg['id'], 'yes' if pkg.get('selected') == v.get('versionCode') else 'NO'),
                '| Source | %s |' % pr.get('source_name', 'MISSING'), '| Source URL | %s |' % pr.get('source_url', 'MISSING'),
                '| Retrieved | %s |' % pr.get('retrieved', 'MISSING'), '| License / terms | %s %s |' % (pr.get('license', 'MISSING'), ('(' + pr['license_url'] + ')') if pr.get('license_url') else ''),
                '| Redistribution | %s %s |' % (pr.get('redistribution', 'MISSING'), pr.get('redistribution_note', '')),
                '| Delivery | %s |' % ('import folder only' if v.get('import_only') else 'download URL'),
                '| ABI / SDK | %s / %s-%s |' % (','.join(v.get('abi', [])) or 'n/a', v.get('min_sdk', '?'), v.get('max_sdk', '')),
                '| Signing certificate (SHA-256) | `%s` via %s |' % (v.get('cert_sha256', '-'), v.get('cert_verified_by', '-')),
                '| Verified by | %s |' % pr.get('verified_by', 'MISSING')]
        for f in v.get('files', []):
            out.append('| File | `%s` %s bytes, SHA-256 `%s` %s |' % (f['name'], f['size'], f['sha256'], ('role ' + f['role']) if f.get('role') else ''))
        for e in v.get('etc', []):
            out.append('| Config file | `%s` -> `%s`, SHA-256 `%s` |' % (e['src'], e['dst'], e['sha256']))
        out.append('')
    dest = a.output or os.path.join(os.path.dirname(base), 'docs', 'SOURCES.md')
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    open(dest, 'w').write('\n'.join(out))
    print('%d build(s) written to %s' % (len(rows), dest))

def merged(path):
    """The manifest plus its sibling (manifest.json <-> apps.json), for cross-file 'requires'."""
    d = os.path.dirname(os.path.abspath(path)); pk = {}
    for n in ('manifest.json', 'apps.json'):
        p = os.path.join(d, n)
        if os.path.exists(p):
            for x in load(p).get('packages', []):
                pk[x['id']] = x
    return pk

def cmd_validate(a):
    m = load(a.manifest); errs, warns = [], []
    base = os.path.dirname(os.path.abspath(a.manifest)); fdir = os.path.join(base, 'files')
    allpk = merged(a.manifest)
    if m.get('schema') not in (1, 2):
        errs.append('schema must be 1 or 2')
    ids = set()
    def closure(pid, seen=None):
        seen = seen or set()
        if pid in seen or pid not in allpk:
            return seen
        seen.add(pid)
        for r in allpk[pid].get('requires', []):
            closure(r, seen)
        return seen
    def etc_of(p):
        out = list(p.get('etc', [])) + list(p.get('extras', []))
        for v in p.get('variants', []):
            out += v.get('etc', [])
        return out
    for p in m.get('packages', []):
        pid = p['id']
        if pid in ids: errs.append('duplicate id %s' % pid)
        ids.add(pid)
        kind = p.get('kind', 'app')
        part = p.get('partition', 'system')
        if kind not in ('app', 'config'): errs.append('%s: kind must be app or config' % pid)
        if part not in PARTS: errs.append('%s: partition must be one of %s' % (pid, PARTS))
        if kind == 'app':
            if p.get('location') not in ('app', 'priv-app'): errs.append('%s: location must be app or priv-app' % pid)
            if not SAFE_NAME.match(p.get('dir', '')): errs.append('%s: unsafe dir' % pid)
            if not p.get('package'): errs.append('%s: no package name' % pid)
        for g in p.get('post_boot_grants', []):
            if not PERM.match(g): errs.append('%s: bad permission name %s' % (pid, g))
        for r in p.get('requires', []):
            if r not in allpk: errs.append('%s requires unknown package %s' % (pid, r))
        sel = p.get('selected')
        vcs = [v.get('versionCode') for v in p.get('variants', [])]
        if sel is not None and sel not in vcs: errs.append('%s: selected %s is not among the builds' % (pid, sel))
        if sel is None and len(set(vcs)) > 1: warns.append('%s: %d builds and none is pinned (devices will refuse it)' % (pid, len(set(vcs))))
        needs_allow = kind == 'app' and p.get('location') == 'priv-app' and p.get('variants')
        if needs_allow:
            want = ('' if part == 'system' else part + '/') + 'etc/permissions/privapp-permissions'
            have = False
            for q in closure(pid):
                for e in etc_of(allpk[q]):
                    d = e.get('dst', '')
                    if d.startswith('system/'): d = d[7:]
                    have |= d.startswith(want)
            if not have: errs.append('%s: privileged app without a privapp-permissions allowlist in the %s partition' % (pid, part))
        for v in p.get('variants', []):
            tag = '%s %s' % (pid, v.get('version'))
            t = v.get('type', 'apk')
            if t == 'apex' and not v.get('unsupported'): errs.append('%s: apex builds must carry an "unsupported" reason' % tag)
            if t not in ('apk', 'apex', 'config'): errs.append('%s: unknown type %s' % (tag, t))
            if m.get('schema') == 2 and kind == 'app' and t == 'apk':
                if v.get('package') != p.get('package'): errs.append('%s: variant package name not pinned' % tag)
                if not HEX64.match(v.get('cert_sha256', '')): errs.append('%s: no signing-certificate pin' % tag)
            if kind == 'app' and t != 'config':
                if not v.get('files'): errs.append('%s: no files' % tag)
                if not v.get('abi'): warns.append('%s: no ABI listed (treated as universal)' % tag)
                roles = [f.get('role') for f in v.get('files', []) if f.get('role')]
                if roles and roles.count('base') != 1: errs.append('%s: split set needs exactly one base' % tag)
                have_splits = {f.get('split') for f in v.get('files', [])}
                for s in v.get('splits_required', []):
                    if s not in have_splits: errs.append('%s: required split %s missing' % (tag, s))
            for f in v.get('files', []):
                if not SAFE_NAME.match(f.get('name', '')): errs.append('%s: unsafe file name %s' % (tag, f.get('name')))
                if not HEX64.match(f.get('sha256', '')): errs.append('%s: bad sha256 for %s' % (tag, f.get('name')))
                if not f.get('size'): errs.append('%s: no size for %s' % (tag, f.get('name')))
                if not f.get('urls'): errs.append('%s: no urls for %s' % (tag, f.get('name')))
                if not f.get('urls') and not v.get('import_only'): errs.append('%s: no urls (mark the build import_only if it is supplied by hand)' % tag)
                for u in f.get('urls', []):
                    if not (u.startswith('https://') or u.startswith('file://')): errs.append('%s: url must be https: %s' % (tag, u))
            pr = v.get('provenance')
            need = ('source_name', 'source_url', 'retrieved', 'license', 'redistribution', 'verified_by')
            if not pr:
                (errs if a.release else warns).append('%s: no provenance (source, license, redistribution terms)' % tag)
            else:
                miss = [k for k in need if not pr.get(k)]
                if miss: (errs if a.release else warns).append('%s: provenance incomplete: %s' % (tag, ', '.join(miss)))
                if pr.get('redistribution') not in REDIST: errs.append('%s: redistribution must be one of %s' % (tag, REDIST))
                if pr.get('redistribution') not in (None, 'permitted') and any(f.get('urls') for f in v.get('files', [])):
                    errs.append('%s: redistribution is "%s" but the build carries download URLs' % (tag, pr.get('redistribution')))
            tc = os.path.join(base, 'trusted-certs.json')
            if os.path.exists(tc) and v.get('cert_sha256'):
                anchors = [c for e in load(tc).get('certs', []) if e.get('package') == p.get('package') for c in e.get('sha256', [])]
                if anchors and v['cert_sha256'] not in anchors: errs.append('%s: certificate is not in trusted-certs.json' % tag)
                if not anchors: (errs if a.release else warns).append('%s: no trusted certificate recorded for %s' % (tag, p.get('package')))
        for e in etc_of(p):
            s, d = e.get('src', ''), e.get('dst', '')
            dd = d[7:] if d.startswith('system/') else d
            if not (SAFE_REL.match(s) and '..' not in s): errs.append('%s: unsafe config source %s' % (pid, s))
            if not (re.match(r'^(etc|product/etc|system_ext/etc)/[A-Za-z0-9._+/-]+$', dd) and '..' not in dd):
                errs.append('%s: config destination must be under etc/, product/etc/ or system_ext/etc/: %s' % (pid, d))
            path = os.path.join(fdir, s)
            if not os.path.exists(path): errs.append('%s: config file %s is missing in files/' % (pid, s))
            elif e.get('sha256') and sha256_file(path) != e['sha256']: errs.append('%s: config file %s changed' % (pid, s))
            elif m.get('schema') == 2 and not e.get('sha256'): errs.append('%s: config file %s has no sha256' % (pid, s))
    pdir = os.path.join(base, 'profiles')
    if os.path.isdir(pdir):
        names = {f[:-5] for f in os.listdir(pdir) if f.endswith('.json')}
        for n in sorted(names):
            pr = load(os.path.join(pdir, n + '.json'))
            for x in pr.get('packages', []):
                if x not in allpk: errs.append('profile %s: unknown package %s' % (n, x))
            if pr.get('extends') and pr['extends'] not in names: errs.append('profile %s: unknown extends %s' % (n, pr['extends']))
    for w in warns: print('WARN ', w)
    for e in errs: print('ERROR', e)
    print('OK' if not errs else '%d error(s)' % len(errs))
    sys.exit(1 if errs else 0)

def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest='cmd', required=True)
    s = sub.add_parser('add'); s.add_argument('manifest'); s.add_argument('--id', required=True)
    s.add_argument('--package-name', required=True); s.add_argument('--version', required=True)
    s.add_argument('--vcode', type=int, required=True); s.add_argument('--abi', action='append')
    s.add_argument('--min-sdk', type=int, required=True); s.add_argument('--max-sdk', type=int)
    s.add_argument('--target-sdk', type=int); s.add_argument('--dpi'); s.add_argument('--type', default='apk', choices=['apk', 'apex'])
    s.add_argument('--url-base', action='append')
    s.add_argument('--file', action='append', required=True, help='PATH or PATH:base or PATH:split:SPLITNAME')
    s.add_argument('--splits-required', action='append'); s.add_argument('--cert-sha256')
    s.add_argument('--verify-cert', action='store_true'); s.add_argument('--allow-parser-only', action='store_true')
    s.add_argument('--select', action='store_true', help='pin this build as the one devices deploy'); add_prov_args(s); s.set_defaults(fn=cmd_add)
    s = sub.add_parser('add-config'); s.add_argument('manifest'); s.add_argument('--id', required=True)
    s.add_argument('--version', required=True); s.add_argument('--vcode', type=int, required=True)
    s.add_argument('--min-sdk', type=int, required=True); s.add_argument('--max-sdk', type=int)
    s.add_argument('--etc', action='append', required=True, help='SRCFILE:DESTINATION, e.g. x.xml:product/etc/permissions/x.xml')
    s.add_argument('--select', action='store_true'); add_prov_args(s); s.set_defaults(fn=cmd_add_config)
    s = sub.add_parser('pin'); s.add_argument('manifest'); s.add_argument('--id', required=True)
    s.add_argument('--vcode', type=int, required=True); s.set_defaults(fn=cmd_pin)
    s = sub.add_parser('verify-cert'); s.add_argument('files', nargs='+'); s.set_defaults(fn=cmd_verify_cert)
    s = sub.add_parser('check'); s.add_argument('manifest'); s.add_argument('dir'); s.set_defaults(fn=cmd_check)
    s = sub.add_parser('inspect'); s.add_argument('files', nargs='+'); s.set_defaults(fn=cmd_inspect)
    s = sub.add_parser('trust'); s.add_argument('manifest'); s.add_argument('--package', required=True)
    s.add_argument('--sha256', required=True); s.add_argument('--source', required=True, help='how this certificate was established'); s.set_defaults(fn=cmd_trust)
    s = sub.add_parser('sources'); s.add_argument('manifest'); s.add_argument('--output'); s.set_defaults(fn=cmd_sources)
    s = sub.add_parser('validate'); s.add_argument('manifest'); s.add_argument('--release', action='store_true', help='provenance and trust anchors are mandatory'); s.set_defaults(fn=cmd_validate)
    args = ap.parse_args(); args.fn(args)

if __name__ == '__main__':
    main()
