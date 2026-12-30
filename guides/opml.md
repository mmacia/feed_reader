# OPML

FeedReader parses OPML subscription lists separately from RSS, Atom, and RDF.
OPML is not registered in `FeedReader.FormatRegistry` since is not a "feed" format, and transform pipelines are not
supported. Applications consume events or results directly and handle accumulation, filtering, and persistence
themselves.

## Local collection and validation

```elixir
{:ok, result} = FeedReader.OPML.parse_file("path/to/subscriptions.opml")
result.outlines
```

For example, nested category outlines:

```xml
<opml version="2.0">
  <head><title>Subscriptions</title></head>
  <body>
    <outline text="News">
      <outline xmlUrl="https://example.com/news.xml" text="News Feed" type="rss"/>
    </outline>
    <outline text="Tech">
      <outline text="Elixir">
        <outline xmlUrl="https://example.com/elixir.xml" text="Elixir Blog" type="rss"/>
      </outline>
    </outline>
  </body>
</opml>
```

`result.outlines` preserves document order and injects outer-to-inner category paths:

```elixir
[
  %{
    "categories" => ["News"],
    "text" => "News Feed",
    "type" => "rss",
    "xmlUrl" => "https://example.com/news.xml"
  },
  %{
    "categories" => ["Tech", "Elixir"],
    "text" => "Elixir Blog",
    "type" => "rss",
    "xmlUrl" => "https://example.com/elixir.xml"
  }
]
```

- `parse_file/2` reads a caller-owned file without modifying or removing it; `parse_binary/2` collects a binary; `parse_stream/2` collects binary chunks directly through normalization and parsing without temporary files. Non-binary chunks return `{:error, :invalid_chunk}` and a non-binary argument to `parse_binary/2` returns `{:error, :invalid_binary}`.
- Local collection returns `%FeedReader.OPML.Result{root: root, head: head, head_info: head_info, outlines: outlines, private: private, status: status}`. `fetch_and_parse/2` returns `%FeedReader.OPML.RemoteResult{}` with `fetch` added.
- Outlines are maps with string keys and original attribute names; category outlines inject `"categories"` while an explicit `"categories"` attribute is preserved. `private` defaults to `%{}` because transforms are not supported.
- Malformed XML returns an error instead of a partial result. Content appended after a completed `</opml>` root is ignored.

`FeedReader.OPML.validate/2`, `validate_file/2`, and `validate_stream/2` check only a bounded root signature: a complete, namespace-less `<opml>` root start tag after an optional BOM, whitespace, declaration, or comments. Truncated, nested, namespaced, or non-OPML roots return `false`, as do invalid binaries, paths, non-enumerables, and invalid chunks; a valid check does not prove the document is valid XML. `validate_file/2` reads at most `:max_detection_bytes` without removing the file. `validate_stream/2` inspects and retains only the bounded prefix, consuming the inspected part of the input; reopen or recreate the input before parsing it. A non-positive/invalid `:max_detection_bytes` disables detection, so parsing returns `{:error, :unknown}`. Feed detection is unchanged and separate: ordinary OPML normally detects as `:unknown`, but the existing RSS substring signature can claim OPML containing `<rss ...>` in a comment or nested markup.

## Streaming sessions and events

```elixir
{:ok, session} = FeedReader.OPML.stream_file("path/to/subscriptions.opml")

session.events
|> Enum.each(fn
  {:opml, metadata} -> inspect(metadata.head)
  {:outline, outline} -> import_outline(outline)
  {:complete, metadata} -> finish(metadata.status)
  {:error, reason} -> handle_parse_error(reason)
end)
```

A `%FeedReader.OPML.Session{}` contains `events`, `fetch`, and `resource`. Events arrive in order: `{:opml, %{root: root, head: head}}` metadata snapshot before outlines; one `{:outline, outline}` per feed outline in document order; then `{:complete, %{root: root, head: head, head_info: head_info, status: :complete}}` with final metadata and status. A parser failure is a terminal `{:error, reason}` event; errors that prevent session creation are returned directly as `{:error, reason}`. Collection builds its result from outline and completion events rather than the initial metadata snapshot. Stopping local enumeration early leaves the caller's file untouched.

## Remote input

```elixir
{:ok, session} = FeedReader.OPML.stream("https://example.com/subscriptions.opml")

try do
  Enum.each(session.events, &handle_event/1)
after
  FeedReader.OPML.close(session)
end
```

`FeedReader.OPML.stream/2` reuses the feed downloader's transport, retry, redirect, TLS, checksum/ETag, header, and download-budget behavior. Remote sessions populate `fetch` (including `final_url`) and `resource` with the owned download. Fully consuming events removes the temporary file; `FeedReader.OPML.close/1` removes it after early stop, parser setup failure, or enumeration error, and is idempotent. Sessions are one-pass: `:replayable` and `:keep_file` are not supported and are ignored. `fetch_and_parse/2` downloads and collects into a `RemoteResult`, closing the owned download on success and on every error path. A conditional HTTP 304 or matching `:previous_checksum` returns `{:ok, :not_modified}` or `{:ok, :not_changed}` with no session or result.

## Options and limits

OPML reuses FeedReader option resolution and configured defaults. Feed-only options (`:format`, `:formats`, `:max_items`, `:item_filter`), `:replayable`, and `:keep_file` are dropped; no transform options are accepted. Parsing options include `:chunk_size` and `:max_detection_bytes` (both positive, 65,536 bytes by default), plus the shared XML limits: `:max_xml_events`, `:max_xml_depth`, `:max_attributes_per_element`, `:max_attribute_bytes`, `:max_feed_metadata_bytes`, `:max_item_bytes`, and `:max_queue_bytes`. OPML defaults `:max_recovery_buffer_bytes` to 4 MiB unless overridden. Limit failures return `{:error, {:resource_limit, key, limit}}` or emit the same reason as a terminal error event. Remote calls also accept the downloader options `:http_client`, `:http_options`, `:previous_etag`, `:previous_checksum`, `:http_retry_attempts`, `:retry_delay`, `:max_compressed_bytes`, `:max_decoded_bytes`, `:max_temp_bytes`, and `:max_expansion_ratio`. See [Resource limits](resource-limits.md) for shared defaults and boundaries.

## Recovery and input boundaries

OPML input runs through FeedReader's streaming XML recovery before parsing. It handles UTF-8 BOMs and leading XML whitespace, UTF-8/ISO-8859-1/Latin-1/US-ASCII declarations, Latin-1 transcoding, predefined/numeric entities and raw ampersands, and quoted-attribute repair across chunk boundaries. Unsupported encoding declarations such as UTF-16 default to UTF-8 and produce a Saxy parse error. See [XML recovery](xml-recovery.md) for exact repair boundaries.

Declared encoding is determined from the bounded detection prefix. For `parse_stream/2`, that prefix is preserved ahead of resumed remaining chunks, so parsing is chunk-boundary independent without buffering the entire input or staging temporary files. Local files remain caller-owned; remote downloads are staged once by the downloader in the session's owned temporary file.

## Compatibility notes for importers

- Remote OPML uses FeedReader's downloader rather than a separate HTTP client. Default transports preserve atoms such as `:forbidden`, `:not_found`, and `:internal_server_error`; custom transports may return `{:http_status, status}` instead, so adapting applications should map both forms if needed.
- The transform pipeline is intentionally absent. Accumulate, filter, and persist outlines in the application (for example with streams). `private` remains an unpopulated struct default, and the legacy `keep_file` option is not supported: caller-owned local files are never deleted and remote sessions never retain downloads.
- Outlines are returned in document order, and only attributes present in the source are retained. Applications that require last-in-document-wins duplicate handling or filtering by outline type/category should adapt the emitted maps.
