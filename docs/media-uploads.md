# Media uploads

The CMS saves pictures, documents and audio with their page. A single multipart
request uses the normal CSRF and CanCan checks for creating or updating that
page. Only administrators currently have these permissions. Adding a section
in JavaScript does not write anything until the editor saves. Trix file
attachments remain unsupported in pages, narratives and buildings.

Use the existing Active Storage service for server-side writes. The application
denies both direct upload initiation and direct disk writes. Keep Rails read
routes and URL helpers available for published files, representations and
Action Text. Check the write routes when upgrading Rails.

## New uploads

| Form | Accepted format | Per-file limit |
| --- | --- | --- |
| CMS picture and photograph contribution | JPEG, PNG | 10 MiB |
| CMS document | PDF | 25 MiB |
| CMS audio | MP3, WAV | 50 MiB |

The photograph model already requires JPEG or PNG. The other choices and
limits are initial policy decisions. Confirm them with editors, particularly
for archival scans, documents and longer recordings. Existing attachments
need no conversion. The separate administrator document library still accepts
general files and external links. Its file formats and limits need a separate
business decision.

For the formats above, the server checks actual byte length and uses Marcel
to identify the file signature without the browser's MIME type or filename.
The extension must agree. This does not validate every frame, detect malicious
content inside a valid container or bound decoded image dimensions. Evaluate
scanning and image resource limits separately. Audio playback requires no
extracted metadata, so Active Storage does not run its audio analyzer.

## Access and operations

* A signed download URL grants read access to whoever holds it. The attachment
  forms require new multipart files. They do not accept signed blob IDs.
  Unpublishing a page does not revoke shared links. Decide separately whether
  restricted documents and unpublished media require authenticated delivery.
* A page save can include several files. Check proxy body limits, temporary
  disk capacity and request timeouts against the **combined** request. Rails
  receives the multipart body before controller validation. Set an ingress
  limit independently of the per-file checks. The editor no longer displays
  per-file progress.
* For Spaces, configure the Rails S3 service with a private bucket and scoped
  credentials per Forge. Verify server-side writes and redirected reads with
  the intended service before migration. No browser write permissions are
  needed. Rails uploads after commit, so a storage failure can leave a record
  without its file. Monitor write errors and reconcile separately.
