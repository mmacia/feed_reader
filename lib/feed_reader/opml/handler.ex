defmodule FeedReader.OPML.Handler do
  @moduledoc false
  @behaviour Saxy.Handler

  alias FeedReader.OPML.{Matcher, Metadata}
  alias FeedReader.XML.ChildAccumulator, as: Acc
  alias FeedReader.XML.NamespaceScope
  alias FeedReader.XMLResourceLimits

  @impl true
  def handle_event(_e, _data, %{error: error} = state) when not is_nil(error), do: {:stop, state}

  def handle_event(e, data, state) when e in [:start_document, :end_document] do
    case XMLResourceLimits.account_event(state.limits, e, data) do
      {:ok, limits} -> {:ok, %{state | limits: limits}}
      {:error, reason} -> {:stop, %{state | error: reason}}
    end
  end

  def handle_event(:start_element, {name, attrs}, state) do
    scope = NamespaceScope.enter(state.namespace_scope, attrs)
    parent = List.first(state.frames)
    role = role(name, scope, attrs, parent)
    limits = start_limits(state.limits, parent, role)

    case XMLResourceLimits.account_event(limits, :start_element, {name, attrs}) do
      {:ok, limits} ->
        state = %{state | namespace_scope: scope, limits: limits}
        state = if role == :root, do: %{state | root: Map.new(attrs)}, else: state

        if parent == nil and not Matcher.element?(name, scope, "opml") do
          {:stop, %{state | error: :invalid_root}}
        else
          state = push_category(state, role)
          {:ok, %{state | frames: [frame(name, role, attrs) | state.frames]}}
        end

      {:error, reason} ->
        {:stop, %{state | limits: limits, error: reason}}
    end
  end

  def handle_event(event, data, state) when event in [:characters, :cdata] do
    case XMLResourceLimits.account_event(state.limits, event, data) do
      {:ok, limits} ->
        {:ok, %{state | limits: limits, frames: append_text(state.frames, data)}}

      {:error, reason} ->
        {:stop, %{state | error: reason}}
    end
  end

  def handle_event(:end_element, name, state) do
    with {:ok, limits} <- XMLResourceLimits.account_event(state.limits, :end_element, name),
         [%{role: role} = frame | rest] <- state.frames do
      limits = if role == :feed, do: XMLResourceLimits.set_scope(limits, :feed), else: limits

      state = %{
        state
        | limits: limits,
          namespace_scope: NamespaceScope.leave(state.namespace_scope),
          frames: rest
      }

      close_frame(frame, state)
    else
      {:error, reason} -> {:stop, %{state | error: reason}}
    end
  end

  def new(sink, opts \\ []) do
    %{
      event_sink: sink,
      namespace_scope: NamespaceScope.new(),
      frames: [],
      limits: XMLResourceLimits.new(opts),
      root: %{},
      head_info: %{},
      error: nil,
      root_closed: false,
      categories: [],
      metadata_emitted: false
    }
  end

  defp start_limits(limits, nil, :root), do: XMLResourceLimits.set_scope(limits, :feed)
  defp start_limits(limits, _parent, :feed), do: XMLResourceLimits.set_scope(limits, :item)
  defp start_limits(limits, _parent, _role), do: limits

  defp append_text([%{role: role} = frame | rest], data) when role in [:content, :head, :body],
    do: [%{frame | text: frame.text <> data} | rest]

  defp append_text(frames, _data), do: frames

  defp frame(name, role, attrs),
    do: %{name: name, role: role, attrs: Map.new(attrs), children: Acc.new(), text: ""}

  defp role(_name, _scope, _attrs, nil), do: :root

  defp role(name, scope, _attrs, %{role: :root}) do
    cond do
      Matcher.element?(name, scope, "head") -> :head
      Matcher.element?(name, scope, "body") -> :body
      true -> :ignored
    end
  end

  defp role(name, scope, attrs, %{role: parent})
       when parent == :body or (is_tuple(parent) and elem(parent, 0) == :category) do
    cond do
      not Matcher.element?(name, scope, "outline") ->
        if parent == :body, do: :content, else: :ignored

      Matcher.category_outline?(name, scope, attrs) ->
        {:category, category(attrs, scope)}

      true ->
        :feed
    end
  end

  defp role(_name, _scope, _attrs, %{role: role}) when role in [:head, :content], do: :content
  defp role(_name, _scope, _attrs, _parent), do: :ignored

  defp category(attrs, scope),
    do: Enum.find_value(["text", "title"], &attribute(attrs, scope, &1))

  defp attribute(attrs, scope, key) do
    Enum.find_value(attrs, fn {name, value} ->
      if Matcher.attribute?(name, scope, key), do: value
    end)
  end

  defp push_category(state, {:category, component}) when component not in [nil, ""],
    do: %{state | categories: [component | state.categories]}

  defp push_category(state, _role), do: state

  defp close_frame(%{role: :root} = frame, state) do
    root = Map.merge(state.root, Acc.finalize(frame.children))
    state = emit_metadata(state, root)
    head = Metadata.head(root)
    head_info = %{"opml" => root}
    state = %{state | head_info: head_info}
    complete = %{root: state.root, head: head, head_info: head_info, status: :complete}
    state.event_sink.({:complete, complete})
    {:halt, %{state | root_closed: true}}
  end

  defp close_frame(%{role: :feed} = frame, state) do
    state = if state.metadata_emitted, do: state, else: emit_metadata(state, current_root(state))
    outline = Map.put_new(frame.attrs, "categories", Enum.reverse(state.categories))
    state.event_sink.({:outline, outline})
    {:ok, state}
  end

  defp close_frame(%{role: {:category, component}}, state) do
    categories = if component in [nil, ""], do: state.categories, else: tl(state.categories)
    {:ok, %{state | categories: categories}}
  end

  defp close_frame(%{role: role} = frame, %{frames: [parent | rest]} = state)
       when role in [:content, :head, :body] and parent.role in [:root, :content, :head, :body] do
    value = Metadata.value(frame.attrs, frame.children, frame.text)
    children = Acc.add(parent.children, frame.name, value)
    {:ok, %{state | frames: [%{parent | children: children} | rest]}}
  end

  defp close_frame(_frame, state), do: {:ok, state}

  defp emit_metadata(%{metadata_emitted: true} = state, _root), do: state

  defp emit_metadata(state, root) do
    state = %{state | metadata_emitted: true}
    state.event_sink.({:opml, %{root: state.root, head: Metadata.head(root)}})
    state
  end

  defp current_root(state) do
    Map.merge(state.root, Acc.finalize(List.last(state.frames).children))
  end
end
