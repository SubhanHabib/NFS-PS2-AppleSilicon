"""Owner-disc catalog identities for the three PAL retail revisions."""
import json

REVISIONS = {
    '20b4c16764d74733c1821645b2d8cb7e6051d10adb9ca7c5856ccd80b7b569d1': (
        'underground-pal-v101', 'Underground (Europe, Australia)', 'SLES_519.67',
        'b45fcad24cb606dc57abd7d3af71f62444c8e7fed9405240f0de16db00f8cb2d'),
    '5ca94496cce5092a2ee7269de294aac27eab877ac2861022e3888ed1be018b25': (
        'underground2-pal-v200', 'Underground 2 (Europe, Australia)', 'SLES_527.25',
        '571ccb42dc0739a0e3277166463e1589dc0ae5b786465e73014439d437c9a4d7'),
    '5949a98565d6ccde0f0fe3176e66bd9595e3710349417719cf761382c9b2582e': (
        'mostwanted-pal-v100', 'Most Wanted (Europe)', 'SLES_535.59',
        'd7080e21e51ef4275e7b1c8484abefe05ba04c5569e409655339346460e245c3'),
}


TAGS = dict(zip(REVISIONS, ('ug', 'ug2', 'mw')))


def catalog(work, modules=()):
    entries = []
    for digest, (key, title, serial, boot) in REVISIONS.items():
        path = work/'revisions'/digest/'inventory.json'
        if not path.exists():
            if TAGS[digest] in modules: raise ValueError('Missing inventory for linked disc: '+key)
            continue
        record = json.loads(path.read_text())
        if (record['imageSHA256'], record['serial'], record['bootSHA256']) != (digest, serial, boot):
            raise ValueError('Wrong private inventory: '+str(path))
        entries.append(dict(id=key, title=title, serial=serial, bootSHA256=boot, importOnly=TAGS[digest] not in modules,
                            preview=TAGS[digest] in modules,
                            required={p['path']:p['sha256'] for p in record['discPrograms']}))
    return entries
