"""Turn the Protomaps light/dark themes (CC0) into the app's offline style.

python tools/make_map_style.py <light-raw.json> <dark-raw.json>
Raw files are the layer lists from vector_map_tiles_pmtiles 1.5.2 (v4).
Changes: one bundled font, local names first, no icon sprites (the app has
none offline). Sources and glyph address are filled in when the app runs.
"""
import json
import sys

NAME = ['coalesce', ['get', 'name'], ['get', 'name:en']]


def fix(layer):
    if layer['type'] != 'symbol':
        return layer
    lay = {k: v for k, v in layer['layout'].items() if not k.startswith('icon-')}
    lay['text-font'] = ['Roboto']
    lay['text-field'] = NAME
    paint = {k: v for k, v in layer.get('paint', {}).items()
             if not k.startswith('icon-')}
    if layer['id'] == 'pois':
        lay.pop('text-offset', None)
    return {**layer, 'layout': lay, 'paint': paint}


for name, path in zip(('light', 'dark'), sys.argv[1:]):
    layers = [fix(l) for l in json.load(open(path, encoding='utf-8'))]
    with open(f'assets/map/{name}.json', 'w', encoding='utf-8', newline='\n') as f:
        json.dump(layers, f, ensure_ascii=False, separators=(',', ':'))
    print(name, len(layers))
