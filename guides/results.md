# Results and normalized data

FeedReader normalizes RSS, Atom, and RDF input into two structs:
`FeedReader.Feed` for feed-level metadata and `FeedReader.Item` for each entry.
Collection APIs wrap them in result structs; streaming APIs emit them as
events.

## Collection results

- `parse_file/2`, `parse_binary/2`, and `parse_stream/2` return
  `{:ok, %FeedReader.ParseResult{feed: feed, items: items,
  item_limit_reached?: limit_reached?}}`.
- `fetch_and_parse/2` returns
  `{:ok, %FeedReader.RemoteResult{feed: feed, items: items, fetch: fetch,
  item_limit_reached?: limit_reached?}}`.
- Collection gathers all accepted items by default. If an optional positive
  `:max_items` cap is reached, parsing stops and `item_limit_reached?` is `true`;
  the returned items may be only a prefix of the feed. If the cap is omitted,
  the field is `false`.

Remote calls may instead return `{:ok, :not_modified}` after a conditional
HTTP 304 or `{:ok, :not_changed}` after a matching decoded-body checksum.
Those outcomes contain no parsed result.

## Stream events

The `events` enumerable in a `%FeedReader.Session{}` emits:

```elixir
{:feed, %FeedReader.Feed{}}
{:item, %FeedReader.Item{}}
{:error, reason}
```

Feed metadata is emitted before items. A parser failure is a terminal error
event; an error that prevents session creation is returned directly from the
API as `{:error, reason}`. See [Streaming and verified parsing](streaming.md)
for consumption and cleanup patterns.

## Feed fields

| Field | Meaning |
| --- | --- |
| `title` | Normalized feed title, with format-specific fallbacks. |
| `description` | Feed description or subtitle when present. |
| `feed_url` | Source URL. For remote parsing this defaults to the final response URL; local parsing defaults to `nil`. |
| `html_url` | Feed's website URL when available. |
| `type` | Built-in format: `:rss`, `:atom`, or `:rdf`. |
| `categories` | Unique category or subject strings. |
| `media` | Ordered image resources. RSS channel images and direct RDF channel image references become `:logo`; Atom feed icons and logos become `:icon` and `:logo`. Feed media is snapshotted before the first item, so later feed-level media is omitted; feeds without items use completed metadata. |
| `extensions` | Extension metadata keyed by namespace URI when retained by the format handler. |

## Item fields

| Field | Meaning |
| --- | --- |
| `uuid` | Source identifier, with a canonical URL fallback for some formats. |
| `title` | Normalized and, for RSS and Atom, sanitized title. |
| `content_full` | Full item content when supplied. |
| `content_summary` | Summary or description, sometimes falling back to title. |
| `language` | Language detected from a bounded sample of item text. |
| `published_at` | Parsed UTC `DateTime` when a usable date is present, otherwise `nil`. See [Date parsing](#date-parsing). |
| `canonical_url` | Item URL; root-relative URLs are resolved against feed URLs. |
| `media` | Ordered image, audio, and video resources from supported item enclosures, Atom content, Media RSS, and eligible HTML fields. Unsupported declarations and unrecognized players are omitted. |
| `author` | Normalized author name when available. |
| `extensions` | Extension metadata keyed by namespace URI when retained by the format handler. |

Fields may be `nil` when the source does not provide a value. Format handlers
also have format-specific fallback behavior for fields other than dates.

## Date parsing

`published_at` is a UTC `DateTime` when a usable date is present, otherwise
`nil`. It is never a `Time`, a naive value, or a fabricated current time. RSS,
Atom, and RDF all use the same internal parser.

Missing, blank, placeholder, time-only, and invalid values are skipped. The
result is `nil` only when no candidate field yields a usable date. Offset-less
timestamps are assumed UTC. Date-only values use midnight at the supplied
offset, or midnight UTC when no offset is supplied, then convert to UTC.

### Candidate fields

The first usable candidate wins. Each field's values are tried in document
order, so an invalid value does not block the next candidate.

| Format | Candidate order |
| --- | --- |
| RSS | `pubDate`, `dc:date`, `dcterms:modified`, `dcterms:created`, `a10:published`, `a10:updated` |
| Atom | `published`, `updated`, `dc:date`, `dcterms:modified`, `dcterms:created` |
| RDF | `dc:date`, `dcterms:modified`, `dcterms:created`, `pubDate`, `a10:updated` |

Dublin Core, DCTerms, and Atom extension fields are matched by namespace URI,
not by prefix spelling, so any declared prefix bound to those URIs works. A
familiar prefix bound to a different URI is ignored. Unbound legacy spellings
(`dc:*`, `dcterms:*`, `a10:*`) and the core names `pubDate`, `published`, and
`updated` remain recognized for compatibility. Feed-level dates are not
inherited by items that have no item date.

### Supported offsets and zones

Offsets may use `Z`, a numeric offset such as `+02:00` or `-0400`, or a bare
hour such as `+02`, with optional whitespace before the offset. `GMT`, `UTC`,
and `UT` mean `+00:00` unless followed by a numeric offset, as in `GMT+2`.

These abbreviations use fixed offsets. Ambiguous names use the noted regional
interpretation.

| Offset | Abbreviations |
| --- | --- |
| `-10:00` | `HST` |
| `-09:00` | `AKST` |
| `-08:00` | `PST`, `AKDT` |
| `-07:00` | `MST`, `PDT` |
| `-06:00` | `CST`, `MDT` |
| `-05:00` | `EST`, `CDT` |
| `-04:00` | `EDT`, `AST` |
| `-03:00` | `ADT` |
| `+00:00` | `WET` |
| `+01:00` | `WEST`, `BST`, `CET` |
| `+02:00` | `CEST`, `EET` |
| `+03:00` | `EEST`, `MSK` |
| `+08:00` | `AWST` |
| `+09:00` | `JST`, `KST` |
| `+09:30` | `ACST` |
| `+10:00` | `AEST` |
| `+10:30` | `ACDT` |
| `+11:00` | `AEDT` |
| `+12:00` | `NZST` |
| `+13:00` | `NZDT` |

`CST` means North American Central Standard Time (`-06:00`), `AST` means
Atlantic Standard Time (`-04:00`), and `BST` means British Summer Time
(`+01:00`), regardless of how another region uses the same abbreviation.

### Examples

| Raw value | Result | Explanation |
| --- | --- | --- |
| `2026-07-28T00:00:00Z` | `2026-07-28 00:00:00Z` | ISO 8601 with `Z`. |
| `2026-10-19T08:12:15-04:00` | `2026-10-19 12:12:15Z` | ISO offset converted to UTC. |
| `2026-10-20T08:12:15,999999-04:00` | `2026-10-20 12:12:15.999999Z` | Comma fraction and offset are preserved. |
| `Tue, 20 Oct 2026 16:01:40 +0200` | `2026-10-20 14:01:40Z` | RFC-style numeric offset. |
| `Fri, 20 Oct 06 16:01:40 GMT` | `2006-10-20 16:01:40Z` | Two-digit year uses the fixed policy. |
| `2026-10-17T17:35:00 +0200` | `2026-10-17 15:35:00Z` | Whitespace before the offset. |
| `2026-10-19 22:20:14 +0200` | `2026-10-19 20:20:14Z` | A space may separate the date and time. |
| `2026-10-20T10:00:00+02` | `2026-10-20 08:00:00Z` | Bare-hour offset. |
| `2026-10-20T10:00:00 GMT+2` | `2026-10-20 08:00:00Z` | `GMT±n` is accepted. |
| `Tue, 20 Oct 2026 16:01:40 EST` | `2026-10-20 21:01:40Z` | Mapped abbreviation. |
| `Tue, 20 Oct 2026 16:01:40 CST` | `2026-10-20 22:01:40Z` | Fixed North American `CST`. |
| `2026-10-20T10:00:00 IST` | `2026-10-20 10:00:00Z` | Unmapped abbreviation; local time assumed UTC. |
| `2026-10-20T10:00:00 Europe/Berlin` | `2026-10-20 10:00:00Z` | IANA name not resolved; local time assumed UTC. |
| `2026-10-12T06:25:24` | `2026-10-12 06:25:24Z` | No offset; assumed UTC. |
| `2015-05-18` | `2015-05-18 00:00:00Z` | Date only; midnight UTC. |
| `19 Oct, 2026 +0530` | `2026-10-18 18:30:00Z` | Date only with an offset; offset applies to midnight. |
| `>2026-10-20T13:56:19-04:00` | `2026-10-20 17:56:19Z` | A leading `>` is stripped. |
| `14:30:00` | `nil` | Time only; no date can be inferred. |
| `2026-10-20T25:61:00Z` | `nil` | Invalid time is not reduced to a date. |
| `Tue, 20 Oct 2026 16:01:40 +2460` | `nil` | Invalid offset. |
| `undefined` / `Invalid Date` | `nil` | Known placeholder, not a parse error. |
| empty `<pubDate>` | `nil` | Blank value, when no later candidate succeeds. |
| missing date element | `nil` | No usable date was supplied. |
| invalid `pubDate`, valid `dc:date` of `2026-10-19 22:20:14` | `2026-10-19 22:20:14Z` | An invalid primary does not block the next field. |

### Special cases

- A leading `>` is removed before parsing. Arbitrary junk recovery beyond the
  supported forms and timezone policy is not promised.
- Date-only conversion can move the result to the previous or next UTC day.
- RFC-style two- and three-digit years use a fixed policy: `00`-`49` mean
  2000-2049, `50`-`99` mean 1950-1999, and a three-digit year is 1900 plus its
  value, so `06` is 2006, `49` is 2049, `50` is 1950, and `106` is 2006.
- Unmapped abbreviations such as `IST` and full IANA names such as
  `Europe/Berlin` are not resolved. When the local date and time are otherwise
  parseable, the built-in formats assume UTC regardless of the host's timezone
  database.
- The built-in formats always use the lenient defaults. The strict
  `assume_timezone: :reject` and `assume_time: :reject` options are internal,
  exist for tests, and are not user configuration.

## Media values

Each `media` entry is a `%FeedReader.Media{}` with `url`, `kind`, `role`,
`mime_type`, `title`, `width`, and `height`. RSS enclosures and Atom enclosure
links support image, audio, and video MIME types; Atom external entry content
supports image and video. Media RSS content may be image, audio, or video; its
kind must be unambiguous from `medium` and/or `type`. Video content accepts
`medium="video"` without a type, a matching `video/*` type, or `video/*` without
a medium. The observed video-medium plus `application/octet-stream` exception
retains that MIME type. Conflicting declarations and blank URLs are omitted;
thumbnails remain images. MIME types are normalized to lowercase without
parameters; invalid optional dimensions and metadata are `nil`.

Recognized Media RSS player URLs and HTML iframe players use `role: :content`
with `mime_type: nil`. HTML5 `<video>` and nested `<source>` URLs also use
`:content`; a valid explicit `video/*` type is retained, while explicit
audio/image source types are skipped. Extensions are never used to guess MIME
types. Recognized player URLs are offline provider identification, not proof that
the URL is playable, safe, or a downloadable file. Supported providers are
YouTube/`youtube-nocookie`, Vimeo, Dailymotion, VideoPress, Wistia, Loom, Tella,
TED, TikTok, PeerTube's video-embed path, and one Embedly layer whose decoded
target is a recognized video player. PeerTube recognition is only a path
heuristic; arbitrary instances cannot be verified without a network request.
Arbitrary iframes and generic/audio players are not accepted.

The RSS/RDF description and `content:encoded` fields and Atom HTML/XHTML
summary/content fields are inspected without changing their stored content.
Plain-text Atom content is not interpreted as HTML. HTML fragments may contain
multiple top-level siblings; inert script/style text is ignored. Lazy iframe
`data-src`/`data-lazy-src` values are used only when `src` is absent, blank, `#`,
`about:blank`, or a `data:image/` placeholder. Otherwise the original `src` is
kept, even if it is unsupported. HTML extraction is enabled by default and can
be disabled with `extract_iframes: false`; the setting also suppresses Atom
XHTML iframe media. See the
[resource limits guide](resource-limits.md#html-iframe-extraction) for its memory
tradeoff. Raw HTML continues to count toward input and event limits.

URLs are trimmed. Single-slash root-relative URLs resolve against the feed's HTML
URL, then source URL; other relative and scheme-relative references remain as-is.
URLs are not fetched, validated, or trusted. Media is collected only from the
documented feed/item locations, not unrelated extension markup. Image/audio
entries preserve source order. Video is item-level only; feed-level media is
unchanged. Video representations are deduplicated per item: YouTube URL variants
match by validated video ID (ignoring player parameters), Vimeo by video ID, and
direct files or other players by normalized URL. A YouTube video URL with `list`
remains the video; playlist-only URLs, including `embed/videoseries`, have a
separate identity keyed by `list`. Playlist contents are never fetched or
enumerated.

For duplicate video representations, structured sources beat HTML; the enclosure
role beats another representation of the same direct file. Vimeo privacy-parameter
URLs beat non-private duplicates and remain intact. Metadata prefers the selected
representation, then fills missing title/dimensions from duplicates in encounter
order. The chosen representation remains at the duplicate group's first position.
No provider ranking is applied; clients can choose among the available distinct
videos.

| Role | Sources |
| --- | --- |
| `:content` | Image-, audio-, or video-identified Media RSS content; Atom external image/video content; iframe and HTML5 video sources in RSS/RDF and Atom HTML/XHTML item content. |
| `:thumbnail` | Image-only Media RSS thumbnail elements, including grouped and content-nested thumbnails. |
| `:enclosure` | RSS image/audio/video enclosures and Atom entry links with `rel="enclosure"` and an image/audio/video MIME type. |
| `:icon`, `:logo` | Atom feed icon/logo; RSS channel image and direct RDF channel image reference are `:logo`. |

Media RSS content accepts `medium="image"`, `"audio"`, or `"video"` with no
type or the matching MIME type, or a supported MIME type with no medium. Video
content can also be inferred from supported player URLs when no type or medium
is declared. When both `medium` and `type` are present, they must agree. Missing
or unsupported declarations are omitted rather than guessed. Thumbnails follow
their element semantics; their MIME type is retained only when it identifies an
image. Feed-level media is unchanged.

Standard RSS and Atom enclosures require a MIME type whose top-level type is
`image`, `audio`, or `video`; other types, including `application/octet-stream`,
are omitted. Atom external `<content src>` supports image and typed video
content; external audio content is not broadened.

RSS and RDF item `description` and `content:encoded` fields, and Atom HTML
`content`/`summary` fields, are parsed for iframe and HTML5 video sources. Atom
XHTML iframe and video elements are also normalized.

## Common errors and limit behavior

Errors are returned as `{:error, reason}`. Common reasons include `:unknown`
for undetected or unregistered formats, `:invalid_url`, `:invalid_path`, HTTP
status errors, XML parser errors, and `{:resource_limit, option, limit}`.
Exact transport and parser reasons can depend on the underlying library.

Collection APIs accept an optional `:max_items` cap. When reached, collection
stops successfully with the items gathered so far and sets
`item_limit_reached?: true`; the rest of the feed is not checked for parse
errors. The cap controls retained item count, not downloaded bytes or input
staging. Without a cap, collection retains every accepted item.
