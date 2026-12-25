"""Owner-disc catalog identities for the retail revisions that are linked, or being prepared, as modules."""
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
    '7b6ad070e8b147ee3347b217493dae99d770e347fe245875034cc7b8e57860df': (
        'carbon-ce-us-v100', "Carbon Collector's Edition (USA)", 'SLUS_214.94',
        'c0612cdfda7c17c1c280b8348903374f118840eddd4e1aa7484e22fd0990dfd5'),
    '1ffe16ad42233f374b69ab6de0c24bb4fc7e6048aa0303fcf95d92f175d82c09': (
        'prostreet-pal-v100', 'ProStreet (Europe)', 'SLES_550.05',
        'c537577b4a1d3c4403b0ec9cd8b8ec918bda5b73f6f5028a365e77c31b26cf62'),
    '4780c0f4cf491c2ab0fb73d63996a2c38178e8067730a6284eb51a3dd2b3c805': (
        'undercover-pal-v100', 'Undercover (Europe)', 'SLES_553.53',
        '26c06c510935f370ec4548b84dc4631689d53a1b7881615a861fbcfb84cecf26'),
}


TAGS = dict(zip(REVISIONS, ('ug', 'ug2', 'mw', 'carbon', 'prostreet', 'undercover')))
# Modules that --pal links: only titles whose reference runs (record, learn, census, race-census) and
# pal_native are done. All six are done (Carbon, ProStreet and Undercover on 24 Dec 2026).
LINKED = ('ug', 'ug2', 'mw', 'carbon', 'prostreet', 'undercover')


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
