defmodule PhoenixKitLocations.CorePinConformanceTest do
  use ExUnit.Case, async: true

  @moduledoc """
  Guards the `:phoenix_kit` requirement against being re-narrowed to a single
  core MINOR, and against a local path override reaching a commit.

  The trap is the three-segment form: `~> 3.14.1` expands to
  `>= 3.14.1 and < 3.15.0`, so no 3.15 or later core satisfies it. The breakage
  lands on CONSUMERS, never here — a host depending on both this module and a
  newer core minor gets an unsolvable dependency set and `mix deps.get` fails
  outright, with no degraded mode. Nothing else in this repo's own test run
  would notice, which is why the check is a test rather than a convention.

  The requirement is `>= 3.14.1 and < 4.0.0`: floor 3.14.1, the core this
  release is verified against (both core features used here predate it —
  table_default's `:toolbar_primary` slot ships since core 3.0.0 and
  `PhoenixKitWeb.PageHeading.assign_edit/3` since 3.12.0 — so neither alone
  forces the floor), ceiling open through every core 3.x. The committed
  dependency must resolve from Hex even
  when this test run uses the documented PHOENIX_KIT_PATH override.
  """

  @must_admit ["3.14.1", "3.14.2", "3.15.0", "3.99.9"]
  @must_reject [
    "2.65.0",
    "3.0.0",
    "3.5.0",
    "3.12.0",
    "3.12.9",
    "3.13.0",
    "3.13.9",
    "3.14.0",
    "4.0.0"
  ]

  setup_all do
    # Evaluate the real project without the local override in a separate VM,
    # leaving this run's Mix project and process-wide environment untouched.
    script = """
    Mix.start()
    Code.compile_file("mix.exs")
    Mix.Project.config()[:deps]
    |> :erlang.term_to_binary()
    |> Base.encode64()
    |> IO.write()
    """

    {output, status} =
      System.cmd(System.find_executable("elixir"), ["-e", script],
        env: [{"PHOENIX_KIT_PATH", nil}],
        stderr_to_stdout: true
      )

    assert status == 0, output
    deps = output |> Base.decode64!() |> :erlang.binary_to_term()
    {:ok, dependency: Enum.find(deps, &(elem(&1, 0) == :phoenix_kit))}
  end

  test "the committed :phoenix_kit dependency uses Hex", %{dependency: dependency} do
    assert {_, requirement, opts} = normalize_dependency(dependency)
    assert is_binary(requirement), "the committed dependency needs a published requirement"

    for key <- [:path, :git, :github, :in_umbrella] do
      refute Keyword.has_key?(opts, key),
             "committed :phoenix_kit dependency uses #{key}; Hex packages need Hex dependencies"
    end
  end

  test "the :phoenix_kit requirement admits every core >= 3.14.1 minor and nothing else", %{
    dependency: dependency
  } do
    {_, requirement, _opts} = normalize_dependency(dependency)

    assert match?({:ok, _parsed}, Version.parse_requirement(requirement)),
           "`:phoenix_kit` requirement #{inspect(requirement)} is not a valid requirement"

    for version <- @must_admit do
      assert Version.match?(version, requirement),
             "`:phoenix_kit` requirement #{inspect(requirement)} rejects core #{version}. " <>
               "A pin that excludes a core minor breaks `mix deps.get` for every host " <>
               "running this module alongside that core. Keep the floor patch-precise " <>
               "and the ceiling open (`>= 3.14.1 and < 4.0.0`), never a three-segment `~>`."
    end

    for version <- @must_reject do
      refute Version.match?(version, requirement),
             "`:phoenix_kit` requirement #{inspect(requirement)} admits core #{version}, " <>
               "which is outside the range this module is verified against."
    end
  end

  defp normalize_dependency({app, requirement}) when is_binary(requirement),
    do: {app, requirement, []}

  defp normalize_dependency({app, opts}) when is_list(opts), do: {app, nil, opts}
  defp normalize_dependency({app, requirement, opts}), do: {app, requirement, opts}
end
