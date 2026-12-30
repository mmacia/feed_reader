defmodule FeedReader.OPML.Parser do
  @moduledoc false

  alias FeedReader.OPML.{Detector, Handler, Result, Session}
  alias FeedReader.{Recovery, XML}

  def parse_file(path, opts) do
    with {:ok, %Session{events: events}} <- stream_file(path, opts), do: collect(events)
  end

  def parse_stream(chunks, opts) do
    event_stream(fn -> prepare_stream(chunks, opts) end, opts)
    |> collect()
  end

  defp prepare_stream(chunks, opts) do
    with {:ok, prefix, tail} <- take_prefix(chunks, opts[:max_detection_bytes]) do
      if Detector.matches_prefix?(prefix) do
        input = prefix_stream(prefix, tail)
        {:ok, Recovery.normalize(input, Recovery.declared_encoding(prefix), opts)}
      else
        close_tail(tail)
        {:error, :unknown}
      end
    end
  end

  def collect(events) do
    events
    |> Enum.reduce_while({[], nil}, fn
      {:outline, outline}, {outlines, _} -> {:cont, {[outline | outlines], nil}}
      # Wait for input cleanup before returning the completed result.
      {:complete, complete}, {outlines, _} -> {:cont, {outlines, {:ok, complete}}}
      {:error, reason}, _acc -> {:halt, {:error, reason}}
      _event, acc -> {:cont, acc}
    end)
    |> case do
      {outlines, {:ok, complete}} ->
        {:ok, struct(Result, Map.put(complete, :outlines, Enum.reverse(outlines)))}

      {:error, _reason} = error ->
        error
    end
  end

  defp take_prefix(chunks, limit) do
    case Enumerable.reduce(chunks, {:cont, {limit, [], nil}}, &prefix_step/2) do
      {:suspended, {_remaining, prefix, pending}, cont} ->
        {:ok, IO.iodata_to_binary(Enum.reverse(prefix)), {cont, pending}}

      {:halted, :invalid_chunk} ->
        {:error, :invalid_chunk}

      {status, {_remaining, prefix, _pending}} when status in [:done, :halted] ->
        {:ok, IO.iodata_to_binary(Enum.reverse(prefix)), nil}
    end
  end

  defp prefix_step(chunk, {remaining, prefix, _}) do
    cond do
      remaining <= 0 ->
        {:suspend, {0, prefix, if(is_binary(chunk), do: chunk, else: :invalid)}}

      not is_binary(chunk) ->
        {:halt, :invalid_chunk}

      byte_size(chunk) < remaining ->
        {:cont, {remaining - byte_size(chunk), [chunk | prefix], nil}}

      byte_size(chunk) == remaining ->
        {:suspend, {0, [chunk | prefix], nil}}

      true ->
        <<part::binary-size(^remaining), rest::binary>> = chunk
        {:suspend, {0, [part | prefix], rest}}
    end
  end

  defp prefix_stream(prefix, tail) do
    Stream.resource(fn -> {prefix, tail} end, &prefix_next/1, fn {_prefix, tail} ->
      close_tail(tail)
    end)
  end

  defp prefix_next({prefix, tail}) when is_binary(prefix), do: {[prefix], {nil, tail}}
  defp prefix_next({nil, nil} = state), do: {:halt, state}

  defp prefix_next({nil, {cont, pending}}) when is_binary(pending),
    do: {[pending], {nil, {cont, nil}}}

  defp prefix_next({nil, {_cont, :invalid}}), do: exit(:invalid_chunk)

  defp prefix_next({nil, {:failed, kind, reason, stack}}),
    do: :erlang.raise(kind, reason, stack)

  defp prefix_next({nil, {cont, nil}}) do
    case cont.({:cont, {0, [], nil}}) do
      {:suspended, {_, _, pending}, next_cont} -> {[], {nil, {next_cont, pending}}}
      _done_or_halted -> {:halt, {nil, nil}}
    end
  catch
    # The source owns cleanup when resuming its continuation raises.
    kind, reason -> {[], {nil, {:failed, kind, reason, __STACKTRACE__}}}
  end

  defp close_tail({cont, _pending}), do: cont.({:halt, {0, [], nil}})
  defp close_tail(_tail), do: :ok

  def stream_file(path, opts) when is_binary(path) do
    with :ok <- regular_file(path),
         {:ok, prefix} <- read_prefix(path, opts),
         true <- Detector.matches_prefix?(prefix) || {:error, :unknown} do
      input =
        path
        |> File.stream!(opts[:chunk_size], [:raw])
        |> Recovery.normalize(Recovery.declared_encoding(prefix), opts)

      events = event_stream(fn -> {:ok, input} end, opts)
      {:ok, %Session{events: events, fetch: nil, resource: nil}}
    end
  end

  def stream_file(_path, _opts), do: {:error, :invalid_path}

  defp regular_file(path) do
    case File.stat(path) do
      {:ok, %{type: :regular}} -> :ok
      {:ok, _stat} -> {:error, :not_a_file}
      {:error, reason} -> {:error, reason}
    end
  end

  defp read_prefix(path, opts) do
    {:ok, file} = File.open(path, [:read, :binary])
    prefix = IO.binread(file, opts[:max_detection_bytes])
    File.close(file)
    {:ok, if(is_binary(prefix), do: prefix, else: "")}
  end

  defp event_stream(prepare, opts) do
    state_fun = fn sink -> Handler.new(sink, opts) end

    Stream.resource(
      fn ->
        XML.Runner.start_prepared(prepare, Handler, state_fun, &XML.Runner.classify/1, opts)
      end,
      &XML.Runner.next_event/1,
      &XML.Runner.stop_parser/1
    )
  end
end
