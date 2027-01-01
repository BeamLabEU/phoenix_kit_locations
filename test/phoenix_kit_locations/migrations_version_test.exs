defmodule PhoenixKitLocations.MigrationsVersionTest do
  @moduledoc """
  How the chain reads its installed version, through core's
  `PhoenixKit.Migrations.ModuleChain`: a missing table, each marker form, and a
  table without a marker. These are the answers the module's own reader gave
  before it moved to core, so an installed site reads the same version. The
  one intended difference is a failed read: it raises, where it used to read 0
  and have `mix phoenix_kit.update` replay the chain from V1.
  """
  use PhoenixKitLocations.DataCase, async: false

  alias PhoenixKit.Migrations.ModuleChain
  alias PhoenixKitLocations.Migrations, as: Chain
  alias PhoenixKitLocations.Test.Repo, as: VersionRepo

  defmodule FailingRepo do
    @moduledoc false
    def query(_sql, _params, _opts), do: {:error, %DBConnection.ConnectionError{message: "down"}}
  end

  defmodule DeadPoolRepo do
    @moduledoc false
    def query(_sql, _params, _opts), do: exit({:noproc, {DBConnection, :execute, []}})
  end

  @moduletag :integration

  @prefix "pk_mc_version_test"
  @table "phoenix_kit_locations"

  setup do
    VersionRepo.query!("CREATE SCHEMA #{@prefix}")
    :ok
  end

  defp create_version_table(comment) do
    VersionRepo.query!("CREATE TABLE #{@prefix}.#{@table} (id integer)")

    if comment do
      VersionRepo.query!("COMMENT ON TABLE #{@prefix}.#{@table} IS '#{comment}'")
    end
  end

  test "a schema without the version table reads 0" do
    assert Chain.migrated_version_runtime(prefix: @prefix) == 0
    assert Chain.migrated_version_runtime(%{prefix: @prefix}) == 0
  end

  for {comment, expected} <- [
        {nil, 0},
        {"pkloc_schema:4", 4},
        {"pkloc_schema:0", 0},
        {"pkloc_schema:-1", 0},
        {"pkloc_schema:4 ", 0},
        {"4", 0},
        {"not a version", 0}
      ] do
    test "a version table commented #{inspect(comment)} reads #{expected}" do
      create_version_table(unquote(comment))
      assert Chain.migrated_version_runtime(prefix: @prefix) == unquote(expected)
    end
  end

  test "the test database's own install reads the current version" do
    assert Chain.migrated_version_runtime() == Chain.current_version()
  end

  for {name, repo} <- [{"a query error", FailingRepo}, {"a dead pool", DeadPoolRepo}] do
    test "#{name} raises instead of reading 0" do
      previous = Application.fetch_env!(:phoenix_kit, :repo)
      on_exit(fn -> Application.put_env(:phoenix_kit, :repo, previous) end)
      Application.put_env(:phoenix_kit, :repo, unquote(repo))

      assert_raise ModuleChain.UnreadableError, ~r/public\.phoenix_kit_locations/, fn ->
        Chain.migrated_version_runtime(prefix: "public")
      end
    end
  end

  test "the marker each target writes is the version read back" do
    create_version_table(nil)

    for version <- 1..Chain.current_version() do
      @prefix |> Chain.up_statements(version) |> List.last() |> VersionRepo.query!()
      assert Chain.migrated_version_runtime(prefix: @prefix) == version
    end

    for version <- [1, 0] do
      @prefix |> Chain.down_statements(version) |> Enum.each(&VersionRepo.query!/1)
      assert Chain.migrated_version_runtime(prefix: @prefix) == version
    end
  end

  test "an invalid prefix raises instead of reading 0" do
    assert_raise ArgumentError, fn -> Chain.migrated_version_runtime(prefix: "bad prefix") end
  end
end
