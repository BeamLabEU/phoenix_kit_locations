defmodule PhoenixKitLocations.Web.ProjectSitesLive do
  @moduledoc """
  The Locations **Sites** tab for the `phoenix_kit_projects` hub — this
  module's `phoenix_kit_project_extensions/0` contribution (see that
  function in `PhoenixKitLocations`).

  Rendered by the projects hub via `live_render` with its embed-session
  contract; linkage is CONFIG-based (`location_uuids`, comma-separated in
  the project's Modules panel) — no FK, no dependency on the projects
  package. Read-only address cards with link-outs to the locations admin.

  Not owner-scoped: it shows every location the project config names to
  anyone the hub lets view the project, including locations owned by an
  account the viewer can't open under `/admin/locations`. The gate is who may
  edit the project's config.

  A configured value that is not a location id, and an id whose location
  cannot be loaded (deleted, or a read failure), are counted and reported
  on the tab, each with its own line, never silently dropped; an id named
  twice is one location. The location form shows each location's id to
  `manage_all` users so it can be copied into the config. "Open location" is
  rendered only for a viewer the location form would let in (the base
  `locations` permission, and `manage_all` or owning the row, the rule
  `Policy.get_location/2` applies), so nobody is sent to a "Location not
  found" page.

  Off-router-mountable: no `handle_params/3` (the hub's hard requirement).
  """

  use Phoenix.LiveView
  use Gettext, backend: PhoenixKitLocations.Gettext

  import PhoenixKitWeb.Components.Core.Button, only: [button: 1]
  import PhoenixKitWeb.Components.Core.EmptyState, only: [empty_state: 1]

  require Logger

  import PhoenixKitLocations.Web.Components.LocationSummary

  alias PhoenixKit.Users.Auth.Scope
  alias PhoenixKitLocations.{Locations, Paths, Policy}
  alias PhoenixKitWeb.Users.Auth, as: WebAuth

  @impl true
  def mount(_params, session, socket) do
    put_embed_locale(session)

    entries = session |> get_in(["config", "location_uuids"]) |> config_entries()
    socket = assign_viewer(socket, session)
    scope = socket.assigns[:phoenix_kit_current_scope]

    {ids, malformed} = split_ids(entries)
    locations = ids |> Enum.map(&safe_get/1) |> Enum.reject(&is_nil/1)

    {:ok,
     assign(socket,
       locations: locations,
       cover_urls: cover_urls(locations, scope),
       openable: openable_uuids(scope, locations),
       locale: session["locale"],
       configured?: entries != [],
       malformed_count: length(malformed),
       missing_count: length(ids) - length(locations)
     )}
  end

  # A `live_render`ed LiveView runs in its own process, which does not inherit
  # the host's Gettext locale; the hub passes it as `session["locale"]`
  # (a content language such as "et" or "en-US" — the catalogue is keyed by
  # the base code).
  defp put_embed_locale(%{"locale" => locale}) when is_binary(locale) and locale != "" do
    base = locale |> String.split(["-", "_"]) |> hd() |> String.downcase()
    Gettext.put_locale(PhoenixKitLocations.Gettext, base)
  end

  defp put_embed_locale(_session), do: :ok

  # Every non-blank comma-separated value, valid id or not: what the
  # project's config names, so the tab can say how many of them it could
  # not show.
  defp config_entries(value) when is_binary(value) do
    value
    |> String.split(",")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp config_entries(_), do: []

  # The ids in canonical form, each once, and the values that are none.
  defp split_ids(entries) do
    {ids, malformed} =
      Enum.reduce(entries, {[], []}, fn entry, {ids, malformed} ->
        case cast_id(entry) do
          {:ok, id} -> {[id | ids], malformed}
          :error -> {ids, [entry | malformed]}
        end
      end)

    {ids |> Enum.reverse() |> Enum.uniq(), malformed}
  end

  # Text form only (36 bytes): `Ecto.UUID.cast/1` also takes any 16 bytes as
  # a raw uuid, so "main-warehouse-1" would pass for a deleted location.
  defp cast_id(<<_::binary-size(36)>> = value), do: Ecto.UUID.cast(value)
  defp cast_id(_value), do: :error

  # The hub's tab session carries the viewer as `current_user_uuid`, not a
  # scope (a `live_render`ed LiveView gets no `on_mount`). Core turns it into
  # one, a deactivated account or a managed organization's uuid without its
  # own session token counting as nobody. Any failure is "no viewer" too: the
  # tab still renders, only without the link-outs.
  defp assign_viewer(socket, session) do
    WebAuth.assign_embedded_current_user(socket, session)
  rescue
    error ->
      Logger.warning("[ProjectSitesLive] cannot resolve the viewer: #{inspect(error)}")
      socket
  catch
    :exit, reason ->
      Logger.warning("[ProjectSitesLive] cannot resolve the viewer: #{inspect(reason)}")
      socket
  end

  # The locations whose edit form this viewer may open: the form needs the
  # base permission (its admin route) and resolves the row through
  # `Policy.get_location/2`, which pins a viewer without `manage_all` to
  # their own owners. Decided from the rows already loaded, with the same
  # rule, so the tab makes no query per card.
  defp openable_uuids(%Scope{} = scope, locations) do
    cond do
      not Scope.can?(scope, "locations") ->
        MapSet.new()

      Policy.manage_all?(scope) ->
        MapSet.new(locations, & &1.uuid)

      true ->
        owners = scope |> Policy.owner_uuids() |> MapSet.new()

        for location <- locations,
            is_binary(location.owner_uuid),
            MapSet.member?(owners, location.owner_uuid),
            into: MapSet.new(),
            do: location.uuid
    end
  end

  defp openable_uuids(_scope, _locations), do: MapSet.new()

  # A locations DB hiccup or stale uuid degrades to a missing card — a
  # contributed extension tab must never crash the host project page.
  defp safe_get(uuid) do
    Locations.get_location(uuid)
  rescue
    _ -> nil
  catch
    :exit, _ -> nil
  end

  # Embedded in the host's project page: a stray message must not crash it.
  @impl true
  def handle_info(msg, socket) do
    Logger.debug("[ProjectSitesLive] ignoring unrelated message: #{inspect(msg)}")
    {:noreply, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex flex-col gap-3">
      <p :if={@malformed_count > 0} id="sites-malformed-config" class="text-sm text-warning">
        {ngettext(
          "%{count} configured value is not a location id.",
          "%{count} configured values are not location ids.",
          @malformed_count
        )}
      </p>
      <p :if={@missing_count > 0} id="sites-missing-config" class="text-sm text-warning">
        {ngettext(
          "%{count} configured location could not be loaded: it was deleted or is unavailable.",
          "%{count} configured locations could not be loaded: they were deleted or are unavailable.",
          @missing_count
        )}
      </p>
      <%= if @locations == [] do %>
        <.empty_state
          variant="card"
          icon="hero-map-pin"
          title={
            if @configured?,
              do: gettext("None of the configured locations can be shown."),
              else: gettext("No sites linked to this project yet.")
          }
          description={
            gettext(
              "Add location UUIDs (comma-separated) in the project's Modules & features panel."
            )
          }
        >
          <.button variant="link" size="sm" navigate={Paths.index()}>
            {gettext("Find them in Locations")}
          </.button>
        </.empty_state>
      <% else %>
        <div class="grid grid-cols-1 sm:grid-cols-2 gap-3">
          <div :for={location <- @locations} class="card border border-base-200 bg-base-100">
            <div class="card-body py-4 gap-1">
              <.location_summary location={location} cover_urls={@cover_urls} locale={@locale} />
              <div :if={MapSet.member?(@openable, location.uuid)} class="card-actions justify-end mt-1">
                <.button variant="ghost" size="xs" navigate={Paths.location_edit(location.uuid)}>
                  {gettext("Open location")}
                </.button>
              </div>
            </div>
          </div>
        </div>
      <% end %>
    </div>
    """
  end
end
