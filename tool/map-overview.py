"""Bundle the 16 zoom-2 Protomaps tiles for browser and offline maps.

Run after tool/map-tiles.mjs, or pass a local world.pmtiles as the first argument.
Map data © OpenStreetMap contributors, https://www.openstreetmap.org/copyright
"""
import gzip
from io import BytesIO
from pathlib import Path
import subprocess
import sys
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

root = Path(__file__).resolve().parents[1]
source = Path(sys.argv[1]) if len(sys.argv) > 1 else root / 'apps/website/public/map/world.pmtiles'
target = root / 'apps/uplink/assets/art/world-z2.zip'
buffer = BytesIO()
with ZipFile(buffer, 'w') as archive:
    for y in range(4):
        for x in range(4):
            mvt = subprocess.check_output(['pmtiles', 'tile', source, '2', str(x), str(y)])
            archive.writestr(ZipInfo(f'{x}/{y}.mvt'), gzip.decompress(mvt), ZIP_DEFLATED)
target.write_bytes(buffer.getvalue())
