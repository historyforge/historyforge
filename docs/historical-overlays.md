# Publish a map or mosaic from HFMaps

Finish editing before adding the layer to HistoryForge. Rectify and crop each
sheet, assemble the mosaic, and check alignment across seams. Verify the public
image signed out. Use only imagery that visitors may keep for a year.

1. Reopen the finished map or mosaic in MapWarper. Choose **Export → Versioned XYZ for HistoryForge → Copy template**. A mosaic has its own revision.
2. As a HistoryForge administrator, open **Map Overlays → Add New** or edit an existing overlay. Paste the full URL into **WMS base URL or XYZ tile template**, including the literal `{z}/{x}/{y}.png?v=…`. Leave **Layers Param** blank. Set the name, year, localities and active status, then save.
3. Check the layer in the Forge and on a building page. Pan, zoom and check opacity.
4. After any subsequent edit, reopen Export and replace each affected URL on every site. Include mosaics containing a corrected sheet.

Both viewers request XYZ tiles directly. They never poll for revisions.
A revision lets browsers reuse unchanged tiles for a year. It does not preserve
a historical raster. An obsolete template can mix previously downloaded tiles
with newly rendered ones. Changing visibility cannot recall cached images.
Use ordinary WMS or unversioned XYZ for layers that still change frequently.
Existing WMS configurations can stay in place.

## Review existing HFMaps overlays

This optional task runs separately on each HistoryForge site after deploying
viewer support. It is never part of database migrations or application startup.
Back up the database and save the preview output, including original URLs.

```sh
bin/rails hfmaps:version_overlays
```

The preview reads public GetCapabilities revisions over HTTPS. It recognizes
maps and mosaics on `maps.historyforge.net` with plain WMS URLs, standard WMS
1.1.1 GetCapabilities links, or unversioned XYZ PNG templates. It includes
inactive overlays for review. It skips custom parameters, nonblank Layers
Param, unavailable public revisions and already versioned URLs. Other hosts
are outside its scope. Investigate request failures before proceeding.

Review the **HistoryForge overlay ID** and source against Map Overlays.
For finished layers only, copy the `id:revision` pairs from the first column
into a comma-separated list. For example, replace both sample pairs below
with approved values from this site's preview.

```sh
PUBLISH=12:0123456789abcdef01234567,34:abcdef0123456789abcdef01 bin/rails hfmaps:version_overlays
```

The task checks revisions again and updates the selected URLs in one transaction.
If a revision changed or an overlay is ineligible, preview again. Confirm the
published layers in both viewers. To undo a change, paste the original URL
back into the overlay and save. No MapWarper files are modified.
