defmodule MobVision.BackendTest do
  use ExUnit.Case, async: false

  alias MobVision.Fake

  @socket Mob.Socket.new(__MODULE__)

  setup do
    on_exit(fn ->
      Application.delete_env(:mob_vision, :backend)
      Fake.reset()
    end)
  end

  test "on the host the native backend answers unsupported instead of raising" do
    assert MobVision.recognize_text(@socket, "/tmp/nope.png") == @socket
    assert_received {:vision, :error, "unsupported"}
  end

  test "a bridge that isn't registered becomes an error message" do
    defmodule UnregisteredNif do
      @moduledoc false
      def recognize_text(_json), do: {:error, :bridge_not_registered}
    end

    assert MobVision.Native.call("{}", UnregisteredNif) == :ok
    assert_received {:vision, :error, "bridge_not_registered"}
  end

  describe "MobVision.Fake" do
    @describetag :tmp_dir

    setup do
      Application.put_env(:mob_vision, :backend, Fake)
      :ok
    end

    test "answers the words set for a path, then the text, in device order", %{tmp_dir: dir} do
      path = Path.join(dir, "page.jpg")
      File.write!(path, "jpeg")
      box = %{x: 0.1, y: 0.1, w: 0.2, h: 0.05}

      words = [
        %{text: "Hydro", box: box, confidence: 0.9},
        %{text: "Québec", box: box, confidence: 0.8}
      ]

      Fake.put_words(path, words)

      MobVision.recognize_text(@socket, path, words: true, lines: true, languages: ["en", "fr"])

      assert_received {:mob_vision_fake, :recognize_text, ^path, opts}
      assert opts[:languages] == ["en", "fr"]

      assert {:messages,
              [
                _fake,
                {:vision, :text, "Hydro Québec"},
                {:vision, :words, ^words},
                {:vision, :lines, []}
              ]} =
               Process.info(self(), :messages)
    end

    test "put_text/2 overrides the text; without words: true no words come", %{tmp_dir: dir} do
      path = Path.join(dir, "page.jpg")
      File.write!(path, "jpeg")
      Fake.put_text(path, "INVOICE\n42")

      MobVision.recognize_text(@socket, path)
      assert_received {:vision, :text, "INVOICE\n42"}
      refute_received {:vision, :words, _}
    end

    test "an unset path reads as empty; a missing file is no_image", %{tmp_dir: dir} do
      path = Path.join(dir, "blank.jpg")
      File.write!(path, "jpeg")
      MobVision.recognize_text(@socket, path, words: true)
      assert_received {:vision, :text, ""}
      assert_received {:vision, :words, []}

      MobVision.recognize_text(@socket, Path.join(dir, "missing.jpg"))
      assert_received {:vision, :error, "no_image"}
    end
  end
end
