# FeedReader

FeedReader fetches and parses RSS, Atom, and RDF feeds—including podcast feeds—
into normalized Elixir data. It detects formats automatically, extracts
supported podcast audio resources, recovers from a small set of common XML
defects, and offers collection with an optional item cap as well as lazy event
streams.

> [!NOTE]
> The [canonical repository](https://git.codeup.net/mmacia/feed_reader) is hosted
> on Codeup. Copies on GitHub, GitLab, and other forges are mirrors for broader
> distribution; project development and updates are maintained in the canonical
> repository.

## Installation

Add FeedReader to your Mix project's dependencies:

```elixir
defp deps do
  [
    {:feed_reader, "~> 0.7.1"}
  ]
end
```

## Quick start

Pass XML directly, or use `parse_file/2` for a local file. Collection APIs gather
all accepted items by default; an optional `:max_items` cap stops parsing early:

```elixir
{:ok, result} = FeedReader.parse_file("path/to/feed.xml")

result.feed.title
Enum.map(result.items, & &1.title)
```

OPML subscription lists use a separate API: `FeedReader.OPML.parse_file/2`,
`parse_binary/2`, `parse_stream/2`, `stream_file/2`, `stream/2`, and
`fetch_and_parse/2`; see the [OPML parsing guide](guides/opml.md).

For a remote URL, `fetch_and_parse/2` downloads and collects the feed. You can
set `:max_items` to stop parsing after a given number of accepted items; when
that happens, `result.item_limit_reached?` is `true`. The complete response is
downloaded before parsing starts. The default HTTP transport follows redirects
automatically, up to five; the final response URL is available in
`result.fetch.final_url`.

```elixir
{:ok, result} =
  FeedReader.fetch_and_parse("https://example.com/feed.xml")

result.feed.title
result.fetch.etag
```

Built-in RSS, Atom, and RDF formats normalize images, audio, and video into media
lists. Read feed-level resources from `result.feed.media` and item resources from
each `item.media` list:

```elixir
result.feed.media
Enum.flat_map(result.items, & &1.media)
```

Image/audio sources include RSS channel images, Atom feed icons/logos, RDF
channel image references, typed image/audio enclosures, Atom external image
content, Media RSS image/audio content, and image-only Media RSS thumbnails.

Video sources include typed enclosures, Atom external video content, Media RSS,
validated YouTube Atom IDs, recognized player iframes, and HTML5 video sources.
HTML-fragment extraction is enabled by default; set `extract_iframes: false` to
skip it. Duplicate video representations are deduplicated per item, retaining
their first source position; no provider ranking is applied. Player URLs identify
pages, not necessarily downloadable files. Duplicate videos are accounted after
deduplication, while their raw HTML still counts toward item and event limits.
FeedReader does not fetch or validate media URLs; all result URLs remain
untrusted. See [Results and normalized data](guides/results.md) for details.

## Application configuration

Set stable options in your application config. For example, configure an
optional collection cap alongside other defaults:

```elixir
config :feed_reader, :options,
  max_items: 500,
  max_xml_depth: 128,
  http_retry_attempts: 3,
  formats: [MyApp.NoticeFormat],
  http_client: MyApp.FeedTransport
```

The configured cap applies to collection calls that omit `:max_items`; per-call
values override it. If no cap is configured, collection gathers all accepted
items:

```elixir
{:ok, result} = FeedReader.parse_file("path/to/feed.xml")
{:ok, capped_result} = FeedReader.parse_file("path/to/feed.xml", max_items: 100)
```

Use `stream_file/2` or `stream/2` to process large feeds incrementally rather
than collecting all items in memory. `parse_stream/2` still collects its result;
its input chunks are staged before parsing.

Request-specific options such as `:feed_url`, `:previous_etag`,
`:previous_checksum`, and `:item_filter` must be supplied per call. See the
[resource limits guide](guides/resource-limits.md) and `FeedReader` API docs for
defaults and details. `:formats` adds custom formats after the built-ins;
`:http_client` selects a custom transport. Custom transports may define and read
their own additional options.

## Architecture

The public API coordinates a small pipeline:

1. Remote requests use a pluggable transport. The downloader consumes raw
   response chunks, decodes supported content encodings, enforces download
   budgets, computes a decoded-body checksum, and stages the result in an owned
   temporary file.
2. The parser inspects a bounded prefix to select RSS, Atom, RDF, or a supplied
   custom format. An explicit format can be selected when detection is
   unsuitable.
3. Streaming XML recovery normalizes supported encoding and markup defects
   before Saxy parses the input. Format handlers normalize metadata and items
   into `FeedReader.Feed` and `FeedReader.Item` values.
4. The parser emits `{:feed, feed}` and `{:item, item}` events. Streaming APIs
   expose those events lazily; collection APIs gather all accepted items by
   default, or stop at an optional item cap.

Remote streaming downloads before returning its session; event parsing then
reads the staged file lazily. A completed stream releases the temporary file.
If remote enumeration stops early, close the session with `FeedReader.close/1`.
Local sessions read caller-owned files and never remove them.

## Guides

- [Parsing and change detection](guides/usage.md) — files, binaries, streams,
  remote URLs, and unchanged-source checks.
- [Streaming and verified parsing](guides/streaming.md) — event lifecycle,
  cleanup, backpressure, and validation passes.
- [Resource limits](guides/resource-limits.md) — parser, download, and
  collection budgets.
- [Results and normalized data](guides/results.md) — result structs, events,
  normalized fields, and common outcomes.
- [Customization](guides/customization.md) — format detection, custom formats,
  transports, and HTTP behavior.
- [XML recovery](guides/xml-recovery.md) — supported repairs and their limits.
- [OPML parsing](guides/opml.md) — validation, collection, streaming, remote
  sessions, and ownership.

See the `FeedReader` module documentation for the complete API and option
reference.

## Contributing

Install [Elixir](https://elixir-lang.org/install.html) 1.20.4 with Erlang/OTP
29.1.2, as specified in `.tool-versions`. Then fetch dependencies and run the
project checks:

```sh
mix deps.get
mix precommit
mix credo --strict
```

Create a branch for your change and submit it as a pull request. `mix precommit`
compiles with warnings treated as errors, checks formatting, and runs the tests.
