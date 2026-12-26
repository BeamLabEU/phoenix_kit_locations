defmodule PhoenixKitLocations.Web.LocationsLive do
  @moduledoc """
  Landing page for the Locations module.

  Handles two actions via tabs:
  - `:index` — list of locations
  - `:types` — list of location types
  """

  use Phoenix.LiveView
  use Gettext, backend: PhoenixKitLocations.Gettext

  require Logger

  import PhoenixKitWeb.Components.Core.Badge, only: [status_badge: 1]
  import PhoenixKitWeb.Components.Core.Button, only: [button: 1]
  import PhoenixKitWeb.Components.Core.EmptyState, only: [empty_state: 1]
  import PhoenixKitWeb.Components.Core.Icon, only: [icon: 1]
  import PhoenixKitWeb.Components.Core.Modal, only: [confirm_modal: 1]
  import PhoenixKitWeb.Components.Core.TableDefault
  import PhoenixKitWeb.Components.Core.TableRowMenu
  import PhoenixKitLocations.Web.Components.LocationSummary
  import PhoenixKitLocations.Web.Components.OwnerComponents

  alias PhoenixKit.Users.Auth
  alias PhoenixKitLocations.Errors
  alias PhoenixKitLocations.Locations
  alias PhoenixKitLocations.Paths
  alias PhoenixKitLocations.Policy
  alias PhoenixKitWeb.Actor

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: gettext("Locations"),
       locations: [],
       location_types: [],
       manage_all: false,
       owner_filter: :all,
       owners: %{},
       cover_urls: %{},
       confirm_delete: nil,
       delete_space_count: 0
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    action = socket.assigns.live_action || :index
    manage_all? = Policy.manage_all?(socket.assigns[:phoenix_kit_current_scope])

    if action == :types and not manage_all? do
      # Types need `locations.manage_all`; the tab keeps the base key only
      # because this LiveView also serves the list (see `admin_tabs/0`).
      {:noreply,
       socket
       |> put_flash(:error, Errors.message(:not_allowed))
       |> push_navigate(to: Paths.index())}
    else
      socket =
        socket
        |> assign(:active_tab, action)
        |> assign_header(action)
        |> assign(:confirm_delete, nil)
        |> assign(:manage_all, manage_all?)
        |> assign(
          :owner_filter,
          if(manage_all?, do: parse_owner_filter(params["owner"]), else: :all)
        )
        |> load_data(action)

      {:noreply, socket}
    end
  end

  # The page title and trail live in the PhoenixKit admin header
  # (`page_title` / `page_section`); the create button sits in the table's
  # toolbar, not the header. Both actions share this LiveView, so a patch
  # between them resets every header key, `page_action` included.
  defp assign_header(socket, :index) do
    assign(socket,
      page_title: gettext("Locations"),
      page_section: nil,
      page_section_path: nil,
      page_action: nil
    )
  end

  defp assign_header(socket, :types) do
    assign(socket,
      page_title: gettext("Types"),
      page_section: gettext("Locations"),
      page_section_path: Paths.index(),
      page_action: nil
    )
  end

  defp load_data(socket, :index) do
    # `Policy` pins a user without `manage_all` to their own locations; the
    # owner filter (always `:all` for them) only narrows a site-wide list.
    locations =
      Policy.list_locations(
        socket.assigns[:phoenix_kit_current_scope],
        owner_filter_opts(socket.assigns.owner_filter)
      )

    owners = if socket.assigns.manage_all, do: owners(locations), else: %{}

    assign(socket,
      locations: locations,
      owners: owners,
      cover_urls: cover_urls(locations, socket.assigns[:phoenix_kit_current_scope])
    )
  rescue
    error ->
      Logger.error("Failed to load locations: #{inspect(error)}")

      put_flash(
        socket,
        :error,
        gettext("Failed to load locations.")
      )
  end

  defp load_data(socket, :types) do
    assign(socket, :location_types, Locations.list_location_types())
  rescue
    error ->
      Logger.error("Failed to load location types: #{inspect(error)}")

      put_flash(
        socket,
        :error,
        gettext("Failed to load location types.")
      )
  end

  # One batched user lookup for every owner on the page.
  defp owners(locations) do
    locations
    |> Enum.map(& &1.owner_uuid)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Auth.get_users_by_uuids()
    |> Map.new(&{to_string(&1.uuid), owner_info(&1)})
  end

  # ── Event handlers ──────────────────────────────────────────────

  @impl true
  # A location's spaces CASCADE with it: counted once here, so the modal
  # can say how many go (as deleting one space reports its descendants).
  def handle_event("show_delete_confirm", %{"uuid" => uuid, "type" => type}, socket) do
    space_count = if type == "location", do: safe_space_count(socket, uuid), else: 0

    {:noreply, assign(socket, confirm_delete: {type, uuid}, delete_space_count: space_count)}
  end

  def handle_event("delete_location", _params, socket) do
    case socket.assigns.confirm_delete do
      {"location", uuid} ->
        do_delete_location(socket, uuid)

      _ ->
        {:noreply, assign(socket, :confirm_delete, nil)}
    end
  end

  def handle_event("delete_location_type", _params, socket) do
    case socket.assigns.confirm_delete do
      {"location_type", uuid} ->
        do_delete_location_type(socket, uuid)

      _ ->
        {:noreply, assign(socket, :confirm_delete, nil)}
    end
  end

  def handle_event("cancel_delete", _params, socket) do
    {:noreply, assign(socket, :confirm_delete, nil)}
  end

  # Defensive catch-all for unmatched messages (e.g. future PubSub
  # broadcasts, MultilangForm hook fall-throughs). Logs at :debug per
  # the workspace sync precedent at AGENTS.md:678-680.
  @impl true
  def handle_info(msg, socket) do
    Logger.debug("[LocationsLive] ignoring unrelated message: #{inspect(msg)}")
    {:noreply, socket}
  end

  defp do_delete_location(socket, uuid), do: do_delete_item(socket, :location, uuid)

  defp do_delete_location_type(socket, uuid), do: do_delete_item(socket, :location_type, uuid)

  defp do_delete_item(socket, kind, uuid) do
    with %{} = record <- fetch_for_delete(kind, uuid, socket),
         {:ok, _} <- delete_for_kind(kind, record, socket) do
      {:noreply,
       socket
       |> put_flash(:info, deleted_message(kind))
       |> assign(:confirm_delete, nil)
       |> load_data(reload_action(kind))}
    else
      nil ->
        {:noreply,
         socket
         |> put_flash(:error, Errors.message(not_found_atom(kind)))
         |> assign(:confirm_delete, nil)
         |> load_data(reload_action(kind))}

      {:error, reason} ->
        Logger.error("Failed to delete #{kind} #{uuid}: #{inspect(reason)}")

        {:noreply,
         socket
         |> put_flash(:error, Errors.message(delete_failed_atom(kind)))
         |> assign(:confirm_delete, nil)
         |> load_data(reload_action(kind))}
    end
  rescue
    error ->
      Logger.error("Unexpected error deleting #{kind} #{uuid}: #{inspect(error)}")

      {:noreply,
       socket
       |> put_flash(:error, Errors.message(:unexpected))
       |> assign(:confirm_delete, nil)}
  end

  # The uuid comes from the client: resolve it against the scope. A location
  # the user may not act on, or a type without `manage_all`, is a not-found.
  defp fetch_for_delete(:location, uuid, socket),
    do: Policy.get_location(socket.assigns[:phoenix_kit_current_scope], uuid)

  defp fetch_for_delete(:location_type, uuid, socket) do
    if Policy.manage_all?(socket.assigns[:phoenix_kit_current_scope]),
      do: Locations.get_location_type(uuid),
      else: nil
  end

  defp delete_for_kind(:location, record, socket) do
    Locations.delete_location(record, Actor.opts(socket))
  end

  defp delete_for_kind(:location_type, record, socket) do
    Locations.delete_location_type(record, Actor.opts(socket))
  end

  defp deleted_message(:location), do: gettext("Location deleted.")
  defp deleted_message(:location_type), do: gettext("Location type deleted.")

  defp not_found_atom(:location), do: :location_not_found
  defp not_found_atom(:location_type), do: :location_type_not_found

  defp delete_failed_atom(:location), do: :location_delete_failed
  defp delete_failed_atom(:location_type), do: :location_type_delete_failed

  defp reload_action(:location), do: :index
  defp reload_action(:location_type), do: :types

  # ── Render ──────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex flex-col w-full px-4 py-6 gap-6">
      <%!-- Title and trail render in the PhoenixKit admin header
           (`assign_header/2`); the owner filter, view toggle and the create
           button share the table's toolbar row. --%>
      <.locations_table
        :if={@active_tab == :index}
        locations={@locations}
        cover_urls={@cover_urls}
        locale={PhoenixKit.Utils.Multilang.current_locale()}
        owners={@owners}
        manage_all={@manage_all}
        owner_filter={@owner_filter}
      />

      <.types_table :if={@active_tab == :types} location_types={@location_types} />

      <.confirm_modal
        show={match?({"location", _}, @confirm_delete)}
        on_confirm="delete_location"
        on_cancel="cancel_delete"
        title={gettext("Delete Location")}
        title_icon="hero-trash"
        messages={[{:warning, location_delete_warning(@delete_space_count)}]}
        confirm_text={gettext("Delete")}
        danger={true}
      />

      <.confirm_modal
        show={match?({"location_type", _}, @confirm_delete)}
        on_confirm="delete_location_type"
        on_cancel="cancel_delete"
        title={gettext("Delete Location Type")}
        title_icon="hero-trash"
        messages={[{:warning, gettext("This will permanently delete this location type. Locations using it will lose the type association.")}]}
        confirm_text={gettext("Delete")}
        danger={true}
      />
    </div>
    """
  end

  defp locations_table(assigns) do
    ~H"""
    <div>
      <.table_default
        variant="zebra" size="sm" toggleable={true}
        id="locations-list" items={@locations}
        card_fields={&location_card_fields(&1, @manage_all, @owners)}
      >
        <:toolbar_title>
          <.owner_filter :if={@manage_all} active={@owner_filter} />
        </:toolbar_title>
        <:toolbar_primary>
          <.button
            size="sm"
            navigate={Paths.location_new()}
            title={gettext("New Location")}
            aria-label={gettext("New Location")}
          >
            <.icon name="hero-plus" class="h-4 w-4" />
            <span class="hidden sm:inline">{gettext("New Location")}</span>
          </.button>
        </:toolbar_primary>
        <:above_cards :if={@locations == []}>
          <.locations_empty owner_filter={@owner_filter} />
        </:above_cards>
        <.table_default_header>
          <.table_default_row>
            <.table_default_header_cell>{gettext("Name")}</.table_default_header_cell>
            <.table_default_header_cell :if={@manage_all}>{owner_column_title()}</.table_default_header_cell>
            <.table_default_header_cell>{gettext("Status")}</.table_default_header_cell>
            <.table_default_header_cell class="text-right whitespace-nowrap">{gettext("Actions")}</.table_default_header_cell>
          </.table_default_row>
        </.table_default_header>
        <.table_default_body>
          <.table_default_row :if={@locations == []}>
            <.table_default_cell colspan={if @manage_all, do: 4, else: 3}>
              <.locations_empty owner_filter={@owner_filter} />
            </.table_default_cell>
          </.table_default_row>
          <.table_default_row :for={location <- @locations}>
            <.table_default_cell>
              <.link navigate={Paths.location_edit(location.uuid)} class="link link-hover font-medium">
                <.location_summary location={location} cover_urls={@cover_urls} locale={@locale} />
              </.link>
              <div :if={location.location_types != []} class="flex flex-wrap gap-1">
                <span :for={t <- location.location_types} class="badge badge-sm badge-outline">{t.name}</span>
              </div>
            </.table_default_cell>
            <.table_default_cell :if={@manage_all} class="text-sm">
              <.owner_label owner_uuid={location.owner_uuid} owners={@owners} />
            </.table_default_cell>
            <.table_default_cell>
              <.status_badge status={location.status} label={status_label(location.status)} />
            </.table_default_cell>
            <.table_default_cell class="text-right whitespace-nowrap">
              <.table_row_menu mode="dropdown" id={"loc-menu-#{location.uuid}"}>
                <.table_row_menu_link navigate={Paths.location_edit(location.uuid)} icon="hero-pencil" label={gettext("Edit")} />
                <.table_row_menu_link navigate={Paths.location_structure(location.uuid)} icon="hero-squares-2x2" label={gettext("Structure")} />
                <.table_row_menu_divider />
                <.table_row_menu_button phx-click="show_delete_confirm" phx-value-uuid={location.uuid} phx-value-type="location" icon="hero-trash" label={gettext("Delete")} variant="error" />
              </.table_row_menu>
            </.table_default_cell>
          </.table_default_row>
        </.table_default_body>
        <:card_header :let={location}>
          <.link navigate={Paths.location_edit(location.uuid)} class="font-medium text-sm link link-hover"><.location_summary location={location} cover_urls={@cover_urls} locale={@locale} /></.link>
        </:card_header>
        <:card_actions :let={location}>
          <.button variant="ghost" size="xs" navigate={Paths.location_edit(location.uuid)}>{gettext("Edit")}</.button>
          <.button variant="ghost" size="xs" navigate={Paths.location_structure(location.uuid)}>{gettext("Structure")}</.button>
          <.button type="button" variant="ghost" size="xs" class="text-error" phx-click="show_delete_confirm" phx-value-uuid={location.uuid} phx-value-type="location">{gettext("Delete")}</.button>
        </:card_actions>
      </.table_default>
    </div>
    """
  end

  defp types_table(assigns) do
    ~H"""
    <div>
      <.table_default
        variant="zebra" size="sm" toggleable={true}
        id="types-list" items={@location_types}
        card_fields={fn t -> [
          %{label: gettext("Description"), value: t.description || "—"},
          %{label: gettext("Status"), value: status_label(t.status)}
        ] end}
      >
        <:toolbar_primary>
          <.button
            size="sm"
            navigate={Paths.type_new()}
            title={gettext("New Type")}
            aria-label={gettext("New Type")}
          >
            <.icon name="hero-plus" class="h-4 w-4" />
            <span class="hidden sm:inline">{gettext("New Type")}</span>
          </.button>
        </:toolbar_primary>
        <:above_cards :if={@location_types == []}>
          <.types_empty />
        </:above_cards>
        <.table_default_header>
          <.table_default_row>
            <.table_default_header_cell>{gettext("Name")}</.table_default_header_cell>
            <.table_default_header_cell>{gettext("Description")}</.table_default_header_cell>
            <.table_default_header_cell>{gettext("Status")}</.table_default_header_cell>
            <.table_default_header_cell class="text-right whitespace-nowrap">{gettext("Actions")}</.table_default_header_cell>
          </.table_default_row>
        </.table_default_header>
        <.table_default_body>
          <.table_default_row :if={@location_types == []}>
            <.table_default_cell colspan={4}>
              <.types_empty />
            </.table_default_cell>
          </.table_default_row>
          <.table_default_row :for={t <- @location_types}>
            <.table_default_cell>
              <.link navigate={Paths.type_edit(t.uuid)} class="link link-hover font-medium">
                {t.name}
              </.link>
            </.table_default_cell>
            <.table_default_cell class="text-sm text-base-content/60">{t.description || "—"}</.table_default_cell>
            <.table_default_cell>
              <.status_badge status={t.status} label={status_label(t.status)} />
            </.table_default_cell>
            <.table_default_cell class="text-right whitespace-nowrap">
              <.table_row_menu mode="dropdown" id={"type-menu-#{t.uuid}"}>
                <.table_row_menu_link navigate={Paths.type_edit(t.uuid)} icon="hero-pencil" label={gettext("Edit")} />
                <.table_row_menu_divider />
                <.table_row_menu_button phx-click="show_delete_confirm" phx-value-uuid={t.uuid} phx-value-type="location_type" icon="hero-trash" label={gettext("Delete")} variant="error" />
              </.table_row_menu>
            </.table_default_cell>
          </.table_default_row>
        </.table_default_body>
        <:card_header :let={t}>
          <.link navigate={Paths.type_edit(t.uuid)} class="font-medium text-sm link link-hover">{t.name}</.link>
        </:card_header>
        <:card_actions :let={t}>
          <.button variant="ghost" size="xs" navigate={Paths.type_edit(t.uuid)}>{gettext("Edit")}</.button>
          <.button type="button" variant="ghost" size="xs" class="text-error" phx-click="show_delete_confirm" phx-value-uuid={t.uuid} phx-value-type="location_type">{gettext("Delete")}</.button>
        </:card_actions>
      </.table_default>
    </div>
    """
  end

  attr(:owner_filter, :atom, required: true)

  # An empty list offers the next step: the first location, or — when a
  # filter is what emptied it — clearing the filter. Creating is never the
  # remedy for a filter miss.
  defp locations_empty(%{owner_filter: :all} = assigns) do
    ~H"""
    <.empty_state icon="hero-map-pin" title={gettext("No locations yet.")}>
      <:cta>
        <.button size="sm" navigate={Paths.location_new()}>
          <.icon name="hero-plus" class="h-4 w-4" /> {gettext("Create your first location")}
        </.button>
      </:cta>
    </.empty_state>
    """
  end

  defp locations_empty(assigns) do
    ~H"""
    <.empty_state icon="hero-map-pin" title={gettext("No locations match this filter.")}>
      <:cta>
        <.button size="sm" variant="ghost" patch={Paths.index()}>
          {gettext("Clear filter")}
        </.button>
      </:cta>
    </.empty_state>
    """
  end

  defp types_empty(assigns) do
    ~H"""
    <.empty_state icon="hero-tag" title={gettext("No location types yet.")}>
      <:cta>
        <.button size="sm" navigate={Paths.type_new()}>
          <.icon name="hero-plus" class="h-4 w-4" /> {gettext("Create your first type")}
        </.button>
      </:cta>
    </.empty_state>
    """
  end

  defp location_card_fields(location, manage_all?, emails) do
    types =
      case location.location_types do
        [] -> []
        types -> [%{label: gettext("Types"), value: Enum.map_join(types, ", ", & &1.name)}]
      end

    owner_card_field(location, manage_all?, emails) ++
      types ++
      [%{label: gettext("Status"), value: status_label(location.status)}]
  end

  # The owner card field only for a site-wide manager; a user scoped to their
  # own locations owns every row they see.
  defp owner_card_field(location, true, emails),
    do: [%{label: owner_column_title(), value: owner_text(location.owner_uuid, emails)}]

  defp owner_card_field(_location, _manage_all, _emails), do: []

  defp status_label("active"), do: gettext("Active")
  defp status_label("inactive"), do: gettext("Inactive")
  defp status_label(other), do: other

  defp location_delete_warning(0),
    do: gettext("This will permanently delete this location. This cannot be undone.")

  defp location_delete_warning(count) do
    ngettext(
      "This will permanently delete this location and its %{count} space. This cannot be undone.",
      "This will permanently delete this location and its %{count} spaces. This cannot be undone.",
      count
    )
  end

  # Only for a location this scope may delete: no count for a foreign uuid.
  defp safe_space_count(socket, uuid) do
    case Policy.get_location(socket.assigns[:phoenix_kit_current_scope], uuid) do
      nil -> 0
      location -> PhoenixKitLocations.Spaces.count_for_location(location.uuid)
    end
  rescue
    _ -> 0
  end
end
