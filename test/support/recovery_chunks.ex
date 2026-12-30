defmodule FeedReader.TestSupport.RecoveryChunks do
  @moduledoc false
  import ExUnit.Assertions

  def assert_chunk_independent(fun, input) do
    baseline = input |> List.wrap() |> fun.() |> Enum.join()
    byte_chunks = for <<byte <- input>>, do: <<byte>>

    assert byte_chunks |> fun.() |> Enum.join() == baseline

    for position <- 1..(byte_size(input) - 1)//1 do
      {left, right} = :erlang.split_binary(input, position)
      assert [left, right] |> fun.() |> Enum.join() == baseline
    end

    baseline
  end
end
