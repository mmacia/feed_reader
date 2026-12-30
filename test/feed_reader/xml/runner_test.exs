defmodule FeedReader.XML.RunnerTest do
  use ExUnit.Case, async: true

  alias FeedReader.XML.Runner

  defmodule Handler do
    @behaviour Saxy.Handler

    @impl true
    def handle_event(:end_element, "root", %{mode: mode} = state) do
      case mode do
        :root_close -> {:halt, %{state | root_closed: true}}
        :transform_stop -> {:halt, %{state | halted: true}}
        :limit_error -> {:stop, %{state | error: {:resource_limit, :max_xml_events, 0}}}
        :unexpected_halt -> {:halt, state}
        :root_error -> {:halt, %{state | root_closed: true, error: :boom}}
        _other -> {:ok, state}
      end
    end

    def handle_event(:end_document, _data, %{mode: :ok_error} = state),
      do: {:ok, %{state | error: :boom}}

    def handle_event(_event, _data, state), do: {:ok, state}
  end

  test "treats a root close as clean completion" do
    assert run(:root_close) == []
  end

  test "treats an intentional transform stop as clean completion" do
    assert run(:transform_stop) == []
  end

  test "propagates a handler error on halt" do
    assert run(:limit_error) == [{:error, {:resource_limit, :max_xml_events, 0}}]
  end

  test "treats an unmarked halt as an unexpected parser halt" do
    assert run(:unexpected_halt) == [{:error, :parser_halted}]
  end

  test "does not let root_closed mask a handler error" do
    assert run(:root_error) == [{:error, :boom}]
  end

  test "propagates an error in an :ok parser state" do
    assert run(:ok_error) == [{:error, :boom}]
  end

  defp run(mode) do
    state_fun = fn _sink ->
      %{mode: mode, error: nil, root_closed: false, halted: false}
    end

    Stream.resource(
      fn -> Runner.start(["<root/>"], __MODULE__.Handler, state_fun, &Runner.classify/1, []) end,
      &Runner.next_event/1,
      &Runner.stop_parser/1
    )
    |> Enum.to_list()
  end
end
