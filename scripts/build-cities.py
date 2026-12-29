#!/usr/bin/env python3
"""
Builds Sources/ElsewhenCore/Resources/cities.tsv by merging scripts/core_cities.json
(1,180 curated cities across ranks 1-4, including 32 South African cities & towns)
with GeoNames cities15000 (CC BY 4.0), deduplicated diacritic-insensitively.

Output format (compact interned UTF-8 TSV for ~10ms load and small DMG footprint):
  Line 1: Z\t<zone0>\t<zone1>\t...
  Line 2: C\t<country0>\t<country1>\t...
  Lines 3+: <name>\t<zoneIdx>\t<lat>\t<lon>\t<rank>\t<countryIdx>\t<pop>
Rows are pre-sorted by (rank ASC, pop DESC, name ASC) so GlobeLOD can slice by rank in O(1).
"""

from collections import Counter
import io
import json
import os
import unicodedata
import urllib.request
import zipfile
from datetime import datetime, timezone
from zoneinfo import ZoneInfo

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CORE_JSON = os.path.join(ROOT, "scripts/core_cities.json")
OUT_TSV = os.path.join(ROOT, "Sources/ElsewhenCore/Resources/cities.tsv")

GEONAMES_CITIES_URL = "https://download.geonames.org/export/dump/cities15000.zip"
GEONAMES_COUNTRIES_URL = "https://download.geonames.org/export/dump/countryInfo.txt"

JAN_REF = datetime(2026, 1, 15, 12, 0, tzinfo=timezone.utc)

COUNTRY_NORMALIZE = {
    "Hong Kong S.A.R.": "Hong Kong",
    "The Netherlands": "Netherlands",
    "The Bahamas": "Bahamas",
    "The Gambia": "Gambia",
    "eSwatini": "Eswatini",
    "Aland": "Aland Islands",
    "Timor Leste": "East Timor",
    "Guinea Bissau": "Guinea-Bissau",
    "Cape Verde": "Cabo Verde",
    "Palestinian Territory": "Palestine",
    "Congo (Brazzaville)": "Republic of the Congo",
    "Congo (Kinshasa)": "Democratic Republic of the Congo",
}

# GeoNames alternate spellings that match existing core cities in the same timezone
GEONAMES_ALIASES = {
    ("new york city", "america/new_york"): "new york",
    ("marrakesh", "africa/casablanca"): "marrakech",
    ("port elizabeth", "africa/johannesburg"): "gqeberha",
    ("nelspruit", "africa/johannesburg"): "mbombela",
}


def fold_ascii(text: str) -> str:
    nfkd = unicodedata.normalize("NFKD", text)
    return "".join(ch for ch in nfkd if not unicodedata.combining(ch)).lower().strip()


def merge_key(name: str, zone: str) -> str:
    folded_name = fold_ascii(name)
    zlow = zone.lower().strip()
    folded_name = GEONAMES_ALIASES.get((folded_name, zlow), folded_name)
    return f"{folded_name}|{zlow}"


def wrap180(deg: float) -> float:
    return ((deg + 180.0) % 360.0) - 180.0


def zone_lon_ok(zone_id: str, lon: float, tz_offset_cache: dict) -> bool:
    if zone_id not in tz_offset_cache:
        try:
            tz = ZoneInfo(zone_id)
            off = tz.utcoffset(JAN_REF)
            tz_offset_cache[zone_id] = (off.total_seconds() / 3600.0 * 15.0) if off is not None else None
        except Exception:
            tz_offset_cache[zone_id] = None
    expected_lon = tz_offset_cache[zone_id]
    if expected_lon is None:
        return False
    return abs(wrap180(lon - expected_lon)) <= 48.0


def fetch_bytes(url: str) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": "Elsewhen-macOS-Builder/1.1"})
    with urllib.request.urlopen(req, timeout=30) as resp:
        return resp.read()


def norm_country(name: str) -> str:
    return COUNTRY_NORMALIZE.get(name, name)


def load_country_names() -> dict:
    raw = fetch_bytes(GEONAMES_COUNTRIES_URL).decode("utf-8", errors="replace")
    countries = {}
    for line in raw.splitlines():
        if not line or line.startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) >= 5:
            iso = parts[0].strip()
            name = parts[4].strip()
            if iso and name:
                countries[iso] = name
    countries["US"] = "United States"
    countries["GB"] = "United Kingdom"
    countries["HK"] = "Hong Kong"
    countries["KR"] = "South Korea"
    countries["TW"] = "Taiwan"
    countries["CZ"] = "Czechia"
    countries["VN"] = "Vietnam"
    return countries


def main():
    tz_cache = {}
    with open(CORE_JSON, "r", encoding="utf-8") as f:
        core_raw = json.load(f)

    records = {}
    for row in core_raw:
        name = str(row[0]).strip()
        zone = str(row[1]).strip()
        lat = float(row[2])
        lon = float(row[3])
        rank = int(row[4])
        country = norm_country(str(row[5]).strip()) if len(row) >= 6 else ""
        if not name or not zone_lon_ok(zone, lon, tz_cache):
            continue
        key = merge_key(name, zone)
        records[key] = {
            "name": name,
            "zone": zone,
            "lat": round(lat, 2),
            "lon": round(lon, 2),
            "rank": rank,
            "country": country,
            "pop": 0,
            "core": True,
        }

    print(f"Loaded {len(records)} verified core cities")

    countries = load_country_names()
    zbytes = fetch_bytes(GEONAMES_CITIES_URL)
    zf = zipfile.ZipFile(io.BytesIO(zbytes))
    txt = zf.read("cities15000.txt").decode("utf-8", errors="replace")

    added = 0
    enriched = 0
    skipped_tz = 0
    for line in txt.splitlines():
        parts = line.split("\t")
        if len(parts) < 18:
            continue
        name = parts[1].strip()
        if not name or "\t" in name:
            continue
        try:
            lat = float(parts[4])
            lon = float(parts[5])
            pop = int(parts[14]) if parts[14] else 0
        except ValueError:
            continue
        iso = parts[8].strip()
        zone = parts[17].strip()
        if not zone or "/" not in zone or zone.startswith("Etc/"):
            continue
        if not zone_lon_ok(zone, lon, tz_cache):
            skipped_tz += 1
            continue

        country = norm_country(countries.get(iso, iso))
        key = merge_key(name, zone)
        if key in records:
            if pop > records[key]["pop"]:
                records[key]["pop"] = pop
                enriched += 1
            if not records[key]["country"] and country:
                records[key]["country"] = country
            continue

        rank = 4 if pop >= 300_000 else 5
        records[key] = {
            "name": name,
            "zone": zone,
            "lat": round(lat, 2),
            "lon": round(lon, 2),
            "rank": rank,
            "country": country,
            "pop": pop,
            "core": False,
        }
        added += 1

    print(f"GeoNames merged: +{added} cities, {enriched} core pops enriched, {skipped_tz} skipped")

    all_rows = sorted(
        records.values(),
        key=lambda r: (r["rank"], -r["pop"], fold_ascii(r["name"])),
    )

    zones = sorted({r["zone"] for r in all_rows})
    zone_idx = {z: i for i, z in enumerate(zones)}
    country_list = sorted({r["country"] for r in all_rows})
    country_idx = {c: i for i, c in enumerate(country_list)}

    with open(OUT_TSV, "w", encoding="utf-8", newline="\n") as out:
        out.write("Z\t" + "\t".join(zones) + "\n")
        out.write("C\t" + "\t".join(country_list) + "\n")
        for r in all_rows:
            out.write(
                f"{r['name']}\t{zone_idx[r['zone']]}\t{r['lat']:.2f}\t{r['lon']:.2f}\t"
                f"{r['rank']}\t{country_idx[r['country']]}\t{r['pop']}\n"
            )

    counts = sorted(Counter(r["rank"] for r in all_rows).items())
    size_kb = os.path.getsize(OUT_TSV) / 1024.0
    print(f"Wrote {len(all_rows)} cities to {OUT_TSV} ({size_kb:.1f} KB), ranks={counts}")


if __name__ == "__main__":
    main()
