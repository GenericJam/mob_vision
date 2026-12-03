defmodule MobVision.Backend do
  @moduledoc """
  What runs `MobVision.recognize_text/3`.

  `MobVision.Native` (the default) calls the plugin NIF; `MobVision.Fake`
  answers without a device, for `mix test`:

      config :mob_vision, backend: MobVision.Fake

  Both run in the calling process (the screen) and deliver the result to it
  as `{:vision, _, _}` messages.
  """

  @doc "Recognize text in `path`; deliver the result to the caller."
  @callback recognize_text(Path.t(), keyword()) :: :ok

  @doc false
  @spec impl() :: module()
  def impl, do: Application.get_env(:mob_vision, :backend, MobVision.Native)
end

defmodule MobVision.Native do
  @moduledoc """
  The device backend: `mob_vision_nif` (iOS Vision, Android ML Kit). On the
  host, where the NIF is not linked, it answers
  `{:vision, :error, "unsupported"}` instead of raising.
  """
  @behaviour MobVision.Backend

  require Logger

  @impl true
  def recognize_text(path, opts), do: call(MobVision.encode_request(path, opts))

  @doc false
  # `nif` is the NIF module (a stub in unit tests).
  @spec call(binary(), module()) :: :ok
  def call(request, nif \\ :mob_vision_nif) do
    case nif.recognize_text(request) do
      :ok -> :ok
      {:error, reason} when is_atom(reason) -> fail(inspect(reason), Atom.to_string(reason))
      other -> fail(inspect(other), "recognition_failed")
    end
  rescue
    e in ErlangError ->
      if e.original == :nif_not_loaded,
        do: fail("nif_not_loaded", "unsupported"),
        else: reraise(e, __STACKTRACE__)
  end

  defp fail(detail, reason) do
    Logger.error("[mob_vision] recognize_text: #{detail}")
    send(self(), {:vision, :error, reason})
    :ok
  end
end
