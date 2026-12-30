defmodule FeedReader.XML.Runner do
  @moduledoc """
  Runs a Saxy parser in a monitored process with demand-driven event delivery.

  The runner sends one demand-signaled event at a time, enforces the serialized
  queue-byte limit, reports parser exits, and stops the parser process when
  enumeration ends early. Callers supply a completion classifier that maps the
  final Saxy result to `:done` or a terminal event.
  """

  alias FeedReader.Options

  @default_chunk_size 65_536

  @doc """
  Classifies a Saxy parse result into a runner completion signal.

  A handler state map may report a terminal error with `:error`, a clean root
  close with `root_closed: true`, or an intentional early stop with
  `halted: true`. Errors take precedence over completion flags; an unmarked
  halt is reported as `:parser_halted`.
  """
  @spec classify(term()) :: :done | {:event, {:error, term()}}
  def classify({:ok, state}) do
    case state_error(state) do
      nil -> :done
      reason -> {:event, {:error, reason}}
    end
  end

  def classify({:error, reason}), do: {:event, {:error, reason}}

  def classify({:halt, state, _rest}) do
    case state_error(state) do
      nil ->
        if completed?(state), do: :done, else: {:event, {:error, :parser_halted}}

      reason ->
        {:event, {:error, reason}}
    end
  end

  def start(input, handler, state_fun, completion_fun, opts) do
    start_prepared(fn -> {:ok, input} end, handler, state_fun, completion_fun, opts)
  end

  # Prepare resource-backed input in the process that will enumerate it.
  @doc false
  def start_prepared(prepare, handler, state_fun, completion_fun, opts) do
    parent = self()
    reference = make_ref()
    chunk_size = Keyword.get(opts, :chunk_size, @default_chunk_size)
    max_queue_bytes = Options.queue_limit(opts)

    {pid, monitor} =
      spawn_monitor(fn ->
        owner_monitor = Process.monitor(parent)
        sink = event_sink(parent, reference, owner_monitor, max_queue_bytes)
        state = state_fun.(sink)

        result =
          try do
            with {:ok, input} <- prepare.() do
              Saxy.parse_stream(input, handler, state, character_data_max_length: chunk_size)
            end
          rescue
            error in FeedReader.Recovery.BufferLimitError -> {:error, error.reason}
          catch
            {^reference, reason} -> {:error, reason}
          end

        send(parent, {reference, completion_fun.(result)})
      end)

    %{reference: reference, pid: pid, monitor: monitor, done?: false}
  end

  def next_event(%{done?: true} = state), do: {:halt, state}

  def next_event(state) do
    send(state.pid, {state.reference, :demand})

    receive do
      {reference, {:event, event}} when reference == state.reference ->
        state = if match?({:error, _reason}, event), do: %{state | done?: true}, else: state
        {[event], state}

      {reference, :done} when reference == state.reference ->
        {:halt, %{state | done?: true}}

      {:DOWN, monitor, :process, _pid, reason} when monitor == state.monitor ->
        if reason == :normal do
          {:halt, %{state | done?: true}}
        else
          {[{:error, reason}], %{state | done?: true}}
        end
    end
  end

  def stop_parser(%{pid: pid, monitor: monitor}) do
    if Process.alive?(pid), do: Process.exit(pid, :kill)
    Process.demonitor(monitor, [:flush])
    :ok
  end

  defp event_sink(parent, reference, owner_monitor, max_queue_bytes) do
    fn event ->
      await_demand(parent, reference, owner_monitor)

      if byte_size(:erlang.term_to_binary(event)) > max_queue_bytes do
        throw({reference, {:resource_limit, :max_queue_bytes, max_queue_bytes}})
      else
        send(parent, {reference, {:event, event}})
      end
    end
  end

  defp await_demand(parent, reference, owner_monitor) do
    receive do
      {^reference, :demand} -> :ok
      {:DOWN, ^owner_monitor, :process, ^parent, _reason} -> exit(:normal)
    end
  end

  defp state_error(%{error: reason}) when not is_nil(reason), do: reason
  defp state_error(_state), do: nil

  defp completed?(%{root_closed: true}), do: true
  defp completed?(%{halted: true}), do: true
  defp completed?(_state), do: false
end
