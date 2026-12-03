defmodule MobVision.Fake do
  @moduledoc """
  A backend for `mix test`: `MobVision.recognize_text/3` answers without a
  device, with the same messages the device sends.

      # config/test.exs
      config :mob_vision, backend: MobVision.Fake

  For a path set with `put_words/2` it answers `{:vision, :text, text}` (the
  words' texts joined by spaces, or the text set with `put_text/2`), then
  `{:vision, :words, words}` when the call asked for `words: true` and
  `{:vision, :lines, []}` for `lines: true`. A path with nothing set reads as
  `""` with no words; a missing file answers `{:vision, :error, "no_image"}`,
  like the device.

  Every request is also sent to the caller as
  `{:mob_vision_fake, :recognize_text, path, opts}`, so a test can assert on
  what the screen asked for.
  """
  @behaviour MobVision.Backend

  @key {__MODULE__, :results}

  @doc "Make `recognize_text/3` on `path` read `words` (`[%{text, box, confidence}]`)."
  @spec put_words(Path.t(), [map()]) :: :ok
  def put_words(path, words) when is_list(words), do: update(path, :words, words)

  @doc "Make `recognize_text/3` on `path` deliver `text` as the plain text."
  @spec put_text(Path.t(), String.t()) :: :ok
  def put_text(path, text) when is_binary(text), do: update(path, :text, text)

  @doc "Forget everything set with `put_words/2` and `put_text/2`."
  @spec reset() :: :ok
  def reset do
    :persistent_term.erase(@key)
    :ok
  end

  @impl true
  def recognize_text(path, opts) do
    send(self(), {:mob_vision_fake, :recognize_text, path, opts})

    if File.regular?(path) do
      result = Map.get(results(), path, %{})
      words = Map.get(result, :words, [])
      text = Map.get_lazy(result, :text, fn -> Enum.map_join(words, " ", & &1.text) end)
      send(self(), {:vision, :text, text})
      if Keyword.get(opts, :words) == true, do: send(self(), {:vision, :words, words})
      if Keyword.get(opts, :lines) == true, do: send(self(), {:vision, :lines, []})
    else
      send(self(), {:vision, :error, "no_image"})
    end

    :ok
  end

  defp update(path, key, value) do
    results = results()

    :persistent_term.put(
      @key,
      Map.put(results, path, Map.put(Map.get(results, path, %{}), key, value))
    )
  end

  defp results, do: :persistent_term.get(@key, %{})
end
