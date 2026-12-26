defmodule PhoenixKitLocations.Web.LocationFormLive do
  @moduledoc """
  Create/edit form for locations with multilang, type toggles, and feature
  checkboxes. What it offers depends on the scope (`PhoenixKitLocations.Policy`):

    * **`locations.manage_all`** (`@mode == :all`) — any location, the owner
      card (`OwnerComponents.owner_picker_card/1`, applied on save), the Files
      card and internal notes.
    * **base `locations` only** (`@mode == :own`) — only locations owned by the
      user or their organization: edit resolves through `Policy.get_location/2`
      at mount AND again on save, create owns the new location to the user's
      organization when they belong to one (else the user), and the
      duplicate-address warning only considers the user's own locations. No
      owner card, Files card or internal notes (the `notes` param is dropped
      server-side).

  `@mode` drives rendering. Every write re-reads the live scope, so a
  mid-session role switch can never widen what a save does; the owner is the
  one write that also needs `@mode == :all`, because a form mounted without
  the owner card holds no owner to apply.
  """

  use Phoenix.LiveView
  use Gettext, backend: PhoenixKitLocations.Gettext

  require Logger

  import PhoenixKitWeb.Components.MultilangForm
  import PhoenixKitWeb.Components.Core.Checkbox, only: [checkbox: 1]
  import PhoenixKitWeb.Components.Core.FormSection, only: [form_section: 1, section_header: 1]
  import PhoenixKitWeb.Components.Core.Icon, only: [icon: 1]
  import PhoenixKitWeb.Components.Core.Input
  import PhoenixKitWeb.Components.Core.Select
  import PhoenixKitWeb.Components.Core.Textarea
  import PhoenixKitLocations.Web.Components.FilesCard, only: [files_card_body: 1]
  import PhoenixKitLocations.Web.Components.LocationTabs, only: [location_tabs: 1]

  import PhoenixKitLocations.Web.Components.OwnerComponents,
    only: [owner_picker_card: 1, owner_picker_rows: 1, owner_info: 1, unknown_owner: 1]

  alias PhoenixKit.Users.Auth
  alias PhoenixKit.Utils.Multilang
  alias PhoenixKitLocations.Attachments
  alias PhoenixKitLocations.Errors
  alias PhoenixKitLocations.Geo
  alias PhoenixKitLocations.Locations
  alias PhoenixKitLocations.Paths
  alias PhoenixKitLocations.Policy
  alias PhoenixKitLocations.Schemas.Location
  alias PhoenixKitLocations.Spaces
  alias PhoenixKitLocations.TranslatedData
  alias PhoenixKitWeb.Actor
  alias PhoenixKitWeb.Components.MediaGallery
  alias PhoenixKitWeb.PageHeading

  @attachment_events ~w(cancel_upload remove_file set_active_upload_scope
                        open_featured_image_picker clear_featured_image close_media_selector)

  @translatable_fields ["name", "description", "public_notes"]
  @preserve_fields %{"status" => :status}
  @custom_city_value "__custom__"

  # Feature keys are paired with a translatable label at render time via
  # `feature_label/1` — keeping the call site literal is what lets
  # `mix gettext.extract` (run in this repo) pick these up.
  @form_tabs PhoenixKitLocations.Web.Components.LocationTabs.form_tabs()

  @feature_keys ~w(
    wheelchair_accessible
    elevator
    parking
    public_transport
    loading_dock
    air_conditioning
    wifi
    restrooms
    security
    cctv
  )

  @impl true
  def mount(params, _session, socket) do
    action = socket.assigns.live_action
    scope = socket.assigns[:phoenix_kit_current_scope]
    mode = if Policy.manage_all?(scope), do: :all, else: :own

    case load_location(action, params, scope, mode) do
      {:not_found, uuid} ->
        Logger.info("Location not found for edit: #{inspect(uuid)}")

        {:ok,
         socket
         |> put_flash(:error, Errors.message(:location_not_found))
         |> push_navigate(to: Paths.index())}

      {location, changeset, linked_type_uuids} ->
        all_types = safe_list_location_types(linked_type_uuids)

        {:ok,
         socket
         |> header_titles(action, location)
         |> assign(
           page_section: gettext("Locations"),
           page_section_path: Paths.index(),
           page_crumbs: [],
           mode: mode,
           action: action,
           form_tab: initial_tab(params),
           photos: photo_selection(location.data || %{}),
           location: location,
           owner: load_owner(mode, location),
           owner_matches: [],
           all_types: all_types,
           # Types a `toggle_type` may name: the active ones offered, plus
           # whatever is already linked (an inactive type survives a save).
           allowed_type_uuids: MapSet.new(Enum.map(all_types, & &1.uuid) ++ linked_type_uuids),
           linked_type_uuids: MapSet.new(linked_type_uuids),
           features: location.features || %{},
           feature_keys: @feature_keys,
           address_warning: nil,
           custom_city: custom_city?(changeset),
           coordinates_unverified: coordinates_unverified?(action, location)
         )
         |> assign_form(changeset)
         |> mount_multilang(open_on: if(action == :edit, do: :viewing_language, else: :primary))
         |> Attachments.init()
         |> maybe_allow_uploads(mode)
         |> Attachments.mount(scope: location_scope(), resource: location)}
    end
  end

  # The Location's scope key for the Files card. Constant — there's
  # only ever one Location per page.
  defp location_scope, do: "location"

  # A new location needs someone to own it unless the scope manages every
  # location. An edit resolves through `Policy`: a foreign, unowned or
  # malformed uuid is a not-found for anyone without `manage_all`.
  defp load_location(:new, _params, scope, mode) do
    if mode == :all or Policy.user_uuid(scope) do
      location = %Location{}
      {location, Locations.change_location(location), []}
    else
      {:not_found, nil}
    end
  end

  defp load_location(:edit, params, scope, _mode) do
    case Policy.get_location(scope, params["uuid"]) do
      nil ->
        {:not_found, params["uuid"]}

      location ->
        # A row saved before the country/state dropdowns holds typed text;
        # the form opens on its codes, which the next save writes.
        {location, Locations.change_location(location, Geo.legacy_fixes(location)),
         safe_linked_type_uuids(location)}
    end
  end

  # `?tab=` is how the Structure page links back to one of the form's panels.
  defp initial_tab(%{"tab" => tab}) when tab in @form_tabs, do: tab
  defp initial_tab(_params), do: "basics"

  defp load_owner(:all, %Location{owner_uuid: owner_uuid}) when is_binary(owner_uuid) do
    case Auth.get_user(owner_uuid) do
      %{uuid: _} = user -> owner_info(user)
      _ -> unknown_owner(owner_uuid)
    end
  rescue
    _ -> unknown_owner(owner_uuid)
  end

  defp load_owner(_mode, _location), do: nil

  defp safe_linked_type_uuids(location) do
    Locations.linked_type_uuids(location.uuid)
  rescue
    error ->
      Logger.error("Failed to load linked types for #{location.uuid}: #{inspect(error)}")
      []
  end

  # The active types are offered; an inactive one shows only while it is
  # linked, marked inactive, so the link can be seen and removed here.
  defp safe_list_location_types(linked_type_uuids) do
    linked = MapSet.new(linked_type_uuids)

    Enum.filter(
      Locations.list_location_types(),
      &(&1.status == "active" or MapSet.member?(linked, &1.uuid))
    )
  rescue
    error ->
      Logger.error("Failed to load location types: #{inspect(error)}")
      []
  end

  # Rendered by the PhoenixKit admin header as "Locations / New location" or
  # "Locations / <name>" (tab: "Edit <name>"); the page body has no header of
  # its own. The name is not a link: the list is the record's only page (the
  # Structure tab is a sibling of this one, not the record's page). It is the
  # name in the viewing language, as the list row that led here showed it and
  # as the name field opens on it.
  defp header_titles(socket, :new, _location),
    do: assign(socket, page_title: gettext("New location"))

  # Core's `PageHeading.assign_edit/3`: tab "Edit <name>", bar "<name>"
  # ("Untitled" when blank), no heading path.
  defp header_titles(socket, :edit, location),
    do:
      PageHeading.assign_edit(
        socket,
        Spaces.translated_name(location, Multilang.current_locale())
      )

  # Keeps the `:changeset` assign (for `<.translatable_field>`) and `:form`
  # (for core `<.input>` / `<.select>` / `<.textarea>` which want a
  # `Phoenix.HTML.FormField` via `@form[:field]`) in sync.
  defp assign_form(socket, %Ecto.Changeset{} = changeset) do
    assign(socket,
      changeset: changeset,
      form: to_form(changeset, as: :location),
      address: address_view(changeset)
    )
  end

  # What the address block renders for the chosen country: its own labels, a
  # dropdown where the library has data (states, cities), free text elsewhere.
  # Until a country is picked, state and city stay plain text.
  defp address_view(changeset) do
    country = Geo.normalize_country(field(changeset, :country))
    state = field(changeset, :state)
    city = field(changeset, :city)
    subdivisions? = country != nil and Geo.subdivisions?(country)
    cities? = country != nil and Geo.cities?(country, state)

    %{
      country: country,
      country_options: Geo.country_options(field(changeset, :country)),
      subdivisions?: subdivisions?,
      state_label:
        if(subdivisions?, do: Geo.subdivision_label(country), else: gettext("State / Region")),
      state_options: if(subdivisions?, do: Geo.subdivision_options(country, state), else: []),
      cities?: cities?,
      city_options:
        if(cities?,
          do:
            Geo.city_options(country, state, city) ++
              [{gettext("Other (enter custom)…"), @custom_city_value}],
          else: []
        ),
      postal_code_label: Geo.postal_code_label(country)
    }
  end

  defp field(changeset, key), do: Ecto.Changeset.get_field(changeset, key) |> to_string()

  # A stored city outside the country/state's list opens directly in custom
  # text mode so the user can edit it or switch back to the list.
  defp custom_city?(changeset) do
    country = Geo.normalize_country(field(changeset, :country))
    state = field(changeset, :state)
    city = field(changeset, :city)

    country != nil and Geo.cities?(country, state) and String.trim(city) != "" and
      not Geo.known_city?(country, state, city)
  end

  # A different country invalidates the state and city picked for the previous
  # one; in the US and Canada the city list belongs to the state, so a new
  # state clears the city too. Selecting the custom sentinel switches into
  # free-text mode with an empty city.
  #
  # "Previous" is what the submitted controls were rendered for
  # (`rendered_country` / `rendered_state`, hidden inputs), not the changeset:
  # an event sent before the reply to a country change arrives after the
  # changeset has moved on, still carrying the old country's state and city.
  # `validate` and `save` both go through here.
  defp update_address_params(params, changeset, custom_city) do
    country = Map.get(params, "country", field(changeset, :country))
    state = Map.get(params, "state", field(changeset, :state))
    {rendered_country, params} = Map.pop(params, "rendered_country", field(changeset, :country))
    {rendered_state, params} = Map.pop(params, "rendered_state", field(changeset, :state))

    cond do
      country != rendered_country ->
        {Map.merge(params, %{"state" => "", "city" => ""}), false}

      state != rendered_state and Geo.cities_by_subdivision?(country) ->
        {Map.put(params, "city", ""), false}

      Map.get(params, "city") == @custom_city_value ->
        {Map.put(params, "city", ""), true}

      true ->
        {params, custom_city}
    end
  end

  @impl true
  def handle_event("form_tab", %{"tab" => tab}, socket) when tab in @form_tabs,
    do: {:noreply, assign(socket, :form_tab, tab)}

  def handle_event("form_tab", _params, socket), do: {:noreply, socket}

  def handle_event("switch_language", %{"lang" => lang_code}, socket) do
    {:noreply, handle_switch_language(socket, lang_code)}
  end

  def handle_event("validate", %{"location" => params}, socket) do
    params =
      TranslatedData.merge_form_params(params, socket, @translatable_fields,
        changeset: socket.assigns.changeset,
        preserve_fields: @preserve_fields
      )

    features = put_features(socket.assigns.features, params)

    {params, custom_city} =
      params
      |> Map.put("features", features)
      |> update_address_params(socket.assigns.changeset, socket.assigns.custom_city)

    changeset =
      socket.assigns.location
      |> Locations.change_location(params)
      |> Map.put(:action, :validate)

    # The duplicate warning describes the address it was computed for: it
    # stays through edits elsewhere in the form and goes once the address
    # changes (the next blur checks the new one).
    address_warning =
      if address_changed?(socket.assigns.changeset, changeset),
        do: nil,
        else: socket.assigns.address_warning

    {:noreply,
     socket
     |> assign_form(changeset)
     |> assign(features: features, address_warning: address_warning, custom_city: custom_city)}
  end

  def handle_event("toggle_custom_city", _params, socket) do
    if socket.assigns.address.cities? do
      # The toggle only swaps the control, never the value: an unlisted city
      # stays selectable in the list as an extra option (`Geo.city_options/3`
      # leads with it), the same rule a legacy country or state follows, so
      # switching modes never silently blanks a stored or typed city.
      {:noreply, assign(socket, :custom_city, not socket.assigns.custom_city)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("toggle_type", %{"uuid" => uuid}, socket) do
    if MapSet.member?(socket.assigns.allowed_type_uuids, uuid) do
      linked = socket.assigns.linked_type_uuids

      linked =
        if MapSet.member?(linked, uuid),
          do: MapSet.delete(linked, uuid),
          else: MapSet.put(linked, uuid)

      {:noreply, assign(socket, :linked_type_uuids, linked)}
    else
      {:noreply, socket}
    end
  end

  # `phx-blur` payloads carry only event metadata (`%{"key" => ..., "value" => ...}`),
  # not the form's serialized params — Phoenix LV's `phx-change` is the only event
  # that serializes the form. Matching `%{"location" => params}` here crashed the LV
  # on every address-field blur with a FunctionClauseError, which auto-reconnected
  # the form and wiped every in-progress field. Read from the changeset instead,
  # which `phx-change="validate"` keeps up-to-date with each keystroke (no debounce
  # on `<.input>`).
  def handle_event("check_address", _params, socket) do
    changeset = socket.assigns.changeset

    exclude_uuid =
      if socket.assigns.action == :edit, do: socket.assigns.location.uuid, else: nil

    similar =
      Locations.find_similar_addresses(
        Ecto.Changeset.get_field(changeset, :address_line_1),
        Ecto.Changeset.get_field(changeset, :city),
        Ecto.Changeset.get_field(changeset, :postal_code),
        exclude_uuid,
        [country: Ecto.Changeset.get_field(changeset, :country)] ++
          Policy.similar_address_opts(socket.assigns[:phoenix_kit_current_scope])
      )

    warning =
      if similar != [] do
        names = Enum.map_join(similar, ", ", & &1.name)
        gettext("Similar address found at: %{names}", names: names)
      end

    {:noreply, assign(socket, :address_warning, warning)}
  end

  def handle_event("save", %{"location" => params}, socket) do
    params =
      TranslatedData.merge_form_params(params, socket, @translatable_fields,
        changeset: socket.assigns.changeset,
        preserve_fields: @preserve_fields
      )

    {params, custom_city} =
      update_address_params(params, socket.assigns.changeset, socket.assigns.custom_city)

    socket = assign(socket, :custom_city, custom_city)

    params =
      params
      |> Map.put("features", put_features(socket.assigns.features, params))
      |> Attachments.inject_attachment_data(socket, location_scope())
      |> put_photo_selection(socket)
      |> drop_admin_only_params(socket)

    save_location(socket, socket.assigns.action, params)
  end

  # ── Owner picker (`locations.manage_all` only) ──
  # The chosen owner is pending until save. `pick_owner` only accepts a uuid
  # from the current search results, so a forged payload can't pick an
  # arbitrary uuid; without `manage_all` every owner event is ignored.

  def handle_event(event, params, socket)
      when event in ["search_owner", "pick_owner", "clear_owner"] do
    if manage_all?(socket), do: owner_event(event, params, socket), else: {:noreply, socket}
  end

  # ── Attachments (featured image modal + inline files dropzone) ──
  # `locations.manage_all` only, checked against the live scope: hiding the
  # Files card is not the gate. Without it every file event is ignored and
  # the upload was never allowed (`maybe_allow_uploads/2`).

  def handle_event(event, params, socket) when event in @attachment_events do
    if manage_all?(socket), do: attachment_event(event, params, socket), else: {:noreply, socket}
  end

  # `pick_owner` only accepts a uuid from the rows this socket last sent, so a
  # forged payload can't pick an arbitrary user. `owner_staged` tells the
  # picker the pick landed (it clears its input).
  defp owner_event("search_owner", %{"q" => query} = params, socket) when is_binary(query) do
    {owners, has_more} = search_owners(query, params["limit"])

    {:noreply,
     socket
     |> assign(owner_matches: owners)
     |> push_event("owner_results", %{
       q: query,
       results: owner_picker_rows(owners),
       has_more: has_more
     })}
  end

  defp owner_event("pick_owner", %{"uuid" => uuid}, socket) do
    case Enum.find(socket.assigns.owner_matches, &(&1.uuid == uuid)) do
      nil ->
        {:noreply, socket}

      owner ->
        {:noreply,
         socket
         |> assign(owner: owner, owner_matches: [])
         |> push_event("owner_staged", %{})}
    end
  end

  defp owner_event("clear_owner", _params, socket) do
    {:noreply, assign(socket, :owner, nil)}
  end

  defp owner_event(_event, _params, socket), do: {:noreply, socket}

  # All take a `scope` via phx-value-scope so multiple Files cards on the
  # same page route to their own state.
  defp attachment_event("cancel_upload", %{"ref" => ref}, socket),
    do: Attachments.cancel_attachment_upload(socket, ref)

  defp attachment_event("remove_file", %{"scope" => "location", "uuid" => uuid}, socket) do
    # Staged removals are not saved yet. A photo still in the stored gallery
    # must not be trashed from the files card, or Cancel leaves a cover that
    # points at a trashed file.
    if uuid in gallery_uuids(socket.assigns),
      do: {:noreply, socket},
      else: Attachments.trash_file(socket, location_scope(), uuid)
  end

  # Marks which Files card the next upload is for. Wired to phx-click on each
  # dropzone label.
  defp attachment_event("set_active_upload_scope", %{"scope" => scope}, socket),
    do: {:noreply, Attachments.set_active_upload_scope(socket, scope)}

  defp attachment_event(_event, _params, socket), do: {:noreply, socket}

  # Uploads exist only for a site-wide manager: a scope without
  # `manage_all` never gets the upload config, so a forged upload has no
  # channel to arrive on.
  defp maybe_allow_uploads(socket, :all), do: Attachments.allow_attachment_upload(socket)
  defp maybe_allow_uploads(socket, _mode), do: socket

  # `@uploads` has no `:attachment_files` entry when uploads were never allowed.
  defp uploads_in_flight?(assigns),
    do: match?(%{attachment_files: %{entries: [_ | _]}}, assigns[:uploads])

  # The fields `check_address` compares (`Locations.find_similar_addresses/5`).
  defp address_changed?(old_changeset, new_changeset) do
    Enum.any?(
      [:address_line_1, :city, :postal_code, :country],
      &(Ecto.Changeset.get_field(old_changeset, &1) != Ecto.Changeset.get_field(new_changeset, &1))
    )
  end

  # Without `manage_all` a new location must have the signed-in user to own
  # it; with neither, nothing is created (fail closed, never a global row).
  defp save_location(socket, :new, params) do
    if manage_all?(socket) or Policy.user_uuid(socket.assigns[:phoenix_kit_current_scope]) do
      create_location(socket, params)
    else
      {:noreply,
       socket
       |> put_flash(:error, Errors.message(:not_allowed))
       |> push_navigate(to: Paths.index())}
    end
  end

  defp save_location(socket, :edit, params), do: update_location(socket, params)

  defp show_save_errors(socket, changeset) do
    fields = Keyword.keys(changeset.errors)

    tab =
      cond do
        :name in fields or :country in fields -> "basics"
        Enum.any?(fields, &(&1 in [:status, :notes, :owner_uuid])) -> "settings"
        true -> "details"
      end

    socket
    |> assign(:form_tab, tab)
    |> assign_form(Map.put(changeset, :action, :validate))
  end

  defp create_location(socket, params) do
    case Locations.create_location(params, Actor.opts(socket) ++ owner_opts(socket)) do
      {:ok, location} ->
        location_folder = Attachments.state(socket, location_scope()).folder_uuid

        _ =
          Attachments.maybe_rename_pending_folder_for(
            location_folder,
            location,
            Actor.opts(socket)[:actor_uuid]
          )

        sync_types_and_redirect(socket, location.uuid, gettext("Location created."))

      {:error, changeset} ->
        {:noreply, show_save_errors(socket, changeset)}
    end
  end

  defp update_location(socket, params) do
    case location_for_save(socket) do
      nil ->
        {:noreply,
         socket
         |> put_flash(:error, Errors.message(:location_not_found))
         |> push_navigate(to: Paths.index())}

      current ->
        changed_photos? =
          manage_all?(socket) and
            socket.assigns.photos != photo_selection(socket.assigns.location.data || %{})

        opts = Keyword.put(Actor.opts(socket), :preserve_photos, not changed_photos?)

        case Locations.update_location(current, params, opts) do
          {:ok, location} ->
            socket
            |> maybe_apply_owner(location)
            |> sync_types_and_redirect(location.uuid, gettext("Location updated."))

          {:error, %Ecto.Changeset{} = changeset} ->
            {:noreply, show_save_errors(socket, changeset)}

          # Deleted in the moment between the re-read above and the save.
          {:error, reason} ->
            {:noreply,
             socket
             |> put_flash(:error, Errors.message(reason))
             |> push_navigate(to: Paths.index())}
        end
    end
  end

  # Re-resolved through `Policy` against the live scope at save time: the
  # location may have been reassigned or deleted, or the role switched, since
  # this page mounted.
  defp location_for_save(socket) do
    Policy.get_location(socket.assigns[:phoenix_kit_current_scope], socket.assigns.location.uuid)
  end

  # The staged owner counts only when the owner card was on the page
  # (`@mode == :all`): a form mounted in `:own` mode never loaded `@owner`,
  # so its nil is "not offered", not a pick of "no owner" - even when the
  # live scope has gained `manage_all` since.
  defp maybe_apply_owner(socket, location) do
    owner_uuid = socket.assigns.owner && socket.assigns.owner.uuid

    if not owner_card?(socket) or owner_uuid == location.owner_uuid do
      socket
    else
      case Locations.set_location_owner(location, owner_uuid, Actor.opts(socket)) do
        {:ok, _location} -> socket
        {:error, _changeset} -> put_flash(socket, :warning, Errors.message(:owner_update_failed))
      end
    end
  end

  @impl true
  def handle_info({MediaGallery, "location-photos", {:changed, uuids}}, socket) do
    if manage_all?(socket),
      do: {:noreply, assign(socket, :photos, valid_uuids(uuids))},
      else: {:noreply, socket}
  end

  # Defensive catch-all for unmatched messages — e.g. future PubSub
  # broadcasts, multilang hook fall-throughs. Logs at :debug per the
  # workspace sync precedent at AGENTS.md:678-680.
  def handle_info(msg, socket) do
    Logger.debug("[LocationFormLive] ignoring unrelated message: #{inspect(msg)}")
    {:noreply, socket}
  end

  defp sync_types_and_redirect(socket, location_uuid, message) do
    type_uuids = MapSet.to_list(socket.assigns.linked_type_uuids)

    case Locations.sync_location_types(location_uuid, type_uuids, Actor.opts(socket)) do
      {:ok, _sync_state} ->
        {:noreply,
         socket
         |> put_flash(:info, message)
         |> push_navigate(to: Paths.index())}

      {:error, _} ->
        Logger.error("Failed to sync location types for #{location_uuid}")

        {:noreply,
         socket
         |> put_flash(:warning, Errors.message(:type_assignment_failed))
         |> push_navigate(to: Paths.index())}
    end
  end

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> assign(
        :lang_data,
        get_lang_data(assigns.changeset, assigns.current_lang, assigns.multilang_enabled)
      )
      |> assign(:gallery_uuids, gallery_uuids(assigns))

    ~H"""
    <div class="flex flex-col w-full px-4 py-8 gap-6">
      <%!-- Form content capped at 5xl (matches AI module pattern). --%>
      <div class="max-w-5xl mx-auto w-full">
        <%!-- One strip: the form's three panels plus, once the location
             is saved, the link to its Structure page. --%>
        <.location_tabs location={@location} active={@form_tab} on_change="form_tab" />
        <div :if={@mode == :all} hidden={@form_tab != "settings"}>
          <.owner_picker_card owner={@owner} />
        </div>
        <.form
          for={@form}
          id="location-form"
          novalidate
          action="#"
          phx-change="validate"
          phx-submit="save"
        >
          <%!-- Keep every field mounted so all tabs submit together. --%>
          <div hidden={@form_tab == "settings"} class="mt-4 space-y-4">
            <%!-- Translatable fields (name, description, public notes) --%>
            <.multilang_tabs
              multilang_enabled={@multilang_enabled}
              language_tabs={@language_tabs}
              current_lang={@current_lang}
              class=""
            />

            <.multilang_fields_wrapper
              multilang_enabled={@multilang_enabled}
              current_lang={@current_lang}
              skeleton_class="flex flex-col gap-5"
              fields_class="flex flex-col gap-5"
            >
              <:skeleton>
                <div class="fieldset">
                  <div class="label">
                    <div class="bg-base-content/15 rounded h-4 w-14 animate-pulse"></div>
                  </div>
                  <div class="bg-base-content/15 rounded-lg h-12 w-full animate-pulse"></div>
                </div>
                <div class="fieldset">
                  <div class="label">
                    <div class="bg-base-content/15 rounded h-4 w-24 animate-pulse"></div>
                  </div>
                  <div class="bg-base-content/15 rounded-lg h-20 w-full animate-pulse"></div>
                </div>
                <div class="fieldset">
                  <div class="label">
                    <div class="bg-base-content/15 rounded h-4 w-20 animate-pulse"></div>
                  </div>
                  <div class="bg-base-content/15 rounded-lg h-20 w-full animate-pulse"></div>
                </div>
              </:skeleton>
              <div hidden={@form_tab != "basics"}>
                <.translatable_field
                  field_name="name"
                  form_prefix="location"
                  changeset={@changeset}
                  schema_field={:name}
                  multilang_enabled={@multilang_enabled}
                  current_lang={@current_lang}
                  primary_language={@primary_language}
                  lang_data={@lang_data}
                  label={gettext("Name")}
                  placeholder={gettext("e.g., Main Office, Downtown Showroom")}
                  required
                  class="w-full"
                />
              </div>
              <div hidden={@form_tab != "details"} class="space-y-4">
                <.translatable_field
                  field_name="description"
                  form_prefix="location"
                  changeset={@changeset}
                  schema_field={:description}
                  multilang_enabled={@multilang_enabled}
                  current_lang={@current_lang}
                  primary_language={@primary_language}
                  lang_data={@lang_data}
                  label={gettext("Description")}
                  type="textarea"
                  placeholder={gettext("Brief description of this location...")}
                  class="w-full"
                />

                <.translatable_field
                  field_name="public_notes"
                  form_prefix="location"
                  changeset={@changeset}
                  schema_field={:public_notes}
                  multilang_enabled={@multilang_enabled}
                  current_lang={@current_lang}
                  primary_language={@primary_language}
                  lang_data={@lang_data}
                  label={gettext("Public Notes")}
                  type="textarea"
                  placeholder={
                    gettext("e.g., Bell is broken — knock loudly, entrance from side street...")
                  }
                  class="w-full"
                />
              </div>
            </.multilang_fields_wrapper>

            <div hidden={@form_tab != "basics"}>
              <%!-- Country decides the state and city lists. Changing it
                   clears them. The hidden inputs say which country and state
                   the controls below were rendered for
                   (`update_address_params/3`). --%>
              <input
                type="hidden"
                name="location[rendered_country]"
                value={@form[:country].value}
              />
              <input type="hidden" name="location[rendered_state]" value={@form[:state].value} />
              <.select
                field={@form[:country]}
                label={gettext("Country")}
                prompt={gettext("Select a country")}
                options={@address.country_options}
              />
            </div>
            <div hidden={@form_tab != "details"} class="space-y-4">
              <.section_header icon="hero-map-pin" title={gettext("Address")} />

              <div :if={@address_warning} class="alert alert-warning text-sm py-2">
                <.icon name="hero-exclamation-triangle" class="h-4 w-4 shrink-0" />
                <span>{@address_warning}</span>
              </div>

              <.input
                field={@form[:address_line_1]}
                type="text"
                label={gettext("Address Line 1")}
                placeholder={gettext("Street address, P.O. box")}
                phx-blur="check_address"
              />

              <.input
                field={@form[:address_line_2]}
                type="text"
                label={gettext("Address Line 2")}
                placeholder={gettext("Apartment, suite, unit, building, floor")}
              />

              <%!-- `check_address` reads the address fields off the
                 changeset. It is bound to Address Line 1 (above) and the
                 postal code: the first and the last field of an address,
                 so editing only the street of a filled address is checked
                 too. --%>
              <div class="grid grid-cols-1 md:grid-cols-3 gap-4">
                <.select
                  :if={@address.subdivisions?}
                  field={@form[:state]}
                  label={@address.state_label}
                  prompt={gettext("Select…")}
                  options={@address.state_options}
                />
                <.input
                  :if={not @address.subdivisions?}
                  field={@form[:state]}
                  type="text"
                  label={@address.state_label}
                />

                <div>
                  <.select
                    :if={@address.cities? and not @custom_city}
                    field={@form[:city]}
                    label={gettext("City")}
                    prompt={gettext("Select…")}
                    options={@address.city_options}
                  />
                  <.input
                    :if={not @address.cities? or @custom_city}
                    field={@form[:city]}
                    type="text"
                    label={gettext("City")}
                    placeholder={gettext("Enter city name")}
                  />
                  <button
                    :if={@address.cities?}
                    id="city-mode-toggle"
                    type="button"
                    phx-click="toggle_custom_city"
                    class="mt-1 link link-hover text-xs text-base-content/60 hover:text-base-content cursor-pointer"
                  >
                    {if @custom_city,
                      do: gettext("Choose from list"),
                      else: gettext("Enter a custom city")}
                  </button>
                </div>

                <.input
                  field={@form[:postal_code]}
                  type="text"
                  label={@address.postal_code_label}
                  phx-blur="check_address"
                />
              </div>

              <%!-- Both or neither (`Location.changeset/2`). Left blank they
                 are filled by the host's geocoder when one is configured
                 with `geocode_on_save` (`PhoenixKitLocations.Geocoder`). --%>
              <div id="location-coordinates" class="grid grid-cols-1 md:grid-cols-2 gap-4">
                <.input
                  field={@form[:latitude]}
                  type="number"
                  step="any"
                  min="-90"
                  max="90"
                  label={gettext("Latitude")}
                  placeholder={gettext("e.g. 59.437")}
                />
                <.input
                  field={@form[:longitude]}
                  type="number"
                  step="any"
                  min="-180"
                  max="180"
                  label={gettext("Longitude")}
                  placeholder={gettext("e.g. 24.7536")}
                />
              </div>
              <p class="-mt-2 text-xs text-base-content/60">
                {coordinates_hint()}
              </p>
              <div
                :if={@coordinates_unverified}
                id="coordinates-unverified"
                role="status"
                class="alert alert-warning text-sm -mt-2"
              >
                <.icon name="hero-exclamation-triangle" class="h-4 w-4" />
                <span>
                  {gettext(
                    "The geocoder could not find this address, so these coordinates were not looked up from it. Check that they still belong to this address."
                  )}
                  <span :if={PhoenixKitLocations.Geocoder.on_save?()}>
                    {gettext("To look them up again, clear both fields and save.")}
                  </span>
                </span>
              </div>

              <.section_header icon="hero-envelope" title={gettext("Contact")} />

              <div class="grid grid-cols-1 md:grid-cols-3 gap-4">
                <.input
                  field={@form[:phone]}
                  type="tel"
                  label={gettext("Phone")}
                  placeholder={gettext("+1 234 567 890")}
                />
                <.input
                  field={@form[:email]}
                  type="email"
                  label={gettext("Email")}
                  placeholder={gettext("location@example.com")}
                />
                <.input
                  field={@form[:website]}
                  type="url"
                  label={gettext("Website")}
                  placeholder={gettext("https://...")}
                />
              </div>

              <.section_header icon="hero-check-circle" title={gettext("Features & Amenities")} />

              <%!-- Real form fields: `validate` / `save` read them from the
                 params (`put_features/2`), so they are keyboard-reachable
                 and submit like any other input. --%>
              <div class="grid grid-cols-2 md:grid-cols-3 gap-3">
                <.checkbox
                  :for={key <- @feature_keys}
                  id={"location-feature-#{key}"}
                  name={"location[features][#{key}]"}
                  checked={feature_on?(Map.get(@features, key))}
                  label={feature_label(key)}
                  class="checkbox-sm"
                  wrapper_class="gap-2"
                />
              </div>
              <%!-- Location types --%>
              <div :if={@all_types != []} class="flex flex-col gap-4">
                <.section_header icon="hero-tag" title={gettext("Location Types")} />
                <p class="text-sm text-base-content/50 -mt-2">
                  {gettext("Click to toggle. A location can have multiple types.")}
                </p>

                <div class="flex flex-wrap gap-2">
                  <label
                    :for={t <- @all_types}
                    class={[
                      "badge badge-lg cursor-pointer gap-1.5 select-none transition-colors",
                      if(MapSet.member?(@linked_type_uuids, t.uuid),
                        do: "badge-primary",
                        else: "badge-ghost hover:badge-outline"
                      )
                    ]}
                    phx-click="toggle_type"
                    phx-value-uuid={t.uuid}
                  >
                    <.icon
                      :if={MapSet.member?(@linked_type_uuids, t.uuid)}
                      name="hero-check"
                      class="h-3.5 w-3.5"
                    />
                    {t.name}
                    <span :if={t.status != "active"} class="opacity-70">
                      ({gettext("inactive")})
                    </span>
                  </label>
                </div>
              </div>
            </div>
          </div>

          <%!-- Folder attachments are separate from the ordered photo gallery. --%>
          <div :if={@mode == :all} hidden={@form_tab != "details"}>
            <div class="card bg-base-100 shadow-lg mt-6">
              <div class="card-body flex flex-col gap-4">
                <.files_card_body
                  scope={location_scope()}
                  state={Attachments.state(%{assigns: assigns}, location_scope())}
                  uploads={@uploads}
                  show_featured={false}
                  excluded_files={@gallery_uuids}
                  files_subtitle={
                    gettext("Floor plans, brochures, certificates. Any file type is accepted.")
                  }
                  remove_file_confirm={
                    gettext(
                      "Remove this file from the location? If it's not attached to any other resource, it will be moved to trash (admins can restore)."
                    )
                  }
                />
              </div>
            </div>
          </div>

          <div hidden={@form_tab != "settings"}>
            <.form_section
              title={if @mode == :all, do: gettext("Internal"), else: gettext("Status")}
              icon={if @mode == :all, do: "hero-lock-closed", else: "hero-adjustments-horizontal"}
              class="mt-6"
              body_class="gap-5"
            >
              <:subtitle :if={@mode == :all}>
                {gettext("This information is only visible to administrators.")}
              </:subtitle>

              <.textarea
                :if={@mode == :all}
                field={@form[:notes]}
                label={gettext("Internal Notes")}
                rows="3"
                placeholder={gettext("Notes only visible to admins...")}
                class="min-h-[5rem]"
              />

              <%!-- The id the projects Sites tab is configured with
                   (`ProjectSitesLive`): shown so it can be copied. --%>
              <div :if={@mode == :all and @action == :edit} class="flex flex-col gap-1">
                <span class="text-sm font-medium">{gettext("Location ID")}</span>
                <div class="flex items-center gap-2">
                  <input
                    id="location-id-value"
                    type="text"
                    readonly
                    value={@location.uuid}
                    class="input input-sm w-full font-mono"
                    aria-label={gettext("Location ID")}
                  />
                  <button
                    type="button"
                    id="location-id-copy"
                    phx-hook="CopyToClipboard"
                    data-copy-target="#location-id-value"
                    class="btn btn-sm btn-outline"
                  >
                    <span data-copy-idle>{gettext("Copy")}</span><span
                      data-copy-feedback
                      class="hidden"
                    >{gettext("Copied!")}</span>
                  </button>
                </div>
                <p class="text-xs text-base-content/60">
                  {gettext("Use this id to link the location to a project's Sites tab.")}
                </p>
              </div>

              <.select
                field={@form[:status]}
                label={gettext("Status")}
                options={[{gettext("Active"), "active"}, {gettext("Inactive"), "inactive"}]}
                class="transition-colors focus-within:select-primary"
              />
            </.form_section>
          </div>
        </.form>
        <div :if={@mode == :all} hidden={@form_tab != "basics"} class="mt-4">
          <.live_component
            module={MediaGallery}
            id="location-photos"
            title={gettext("Photos")}
            selected={@photos}
            featured_first={true}
            scope_folder_id={Attachments.state(%{assigns: assigns}, location_scope()).folder_uuid}
            phoenix_kit_current_scope={assigns[:phoenix_kit_current_scope]}
            phoenix_kit_current_user={assigns[:phoenix_kit_current_user]}
          />
        </div>
        <%!-- Actions. Hand-rolled rather than core's `form_actions`:
             Save is disabled while uploads are in flight, and
             `form_actions` has no way to disable its submit button. --%>
        <div class="flex justify-end gap-3 mt-6">
          <.link navigate={Paths.index()} class="btn btn-ghost">{gettext("Cancel")}</.link>
          <button
            type="submit"
            form="location-form"
            class="btn btn-primary phx-submit-loading:opacity-75"
            disabled={uploads_in_flight?(assigns)}
            phx-disable-with={
              if @action == :new, do: gettext("Creating..."), else: gettext("Saving...")
            }
          >
            {cond do
              uploads_in_flight?(assigns) -> gettext("Waiting for uploads...")
              @action == :new -> gettext("Create Location")
              true -> gettext("Save Changes")
            end}
          </button>
        </div>
      </div>
    </div>
    """
  end

  # The feature checkboxes submit `"true"` / `"false"` (core's checkbox adds a
  # hidden `"false"`). Only known keys are read from the params, and keys the
  # form doesn't offer keep their stored value.
  defp put_features(features, %{"features" => submitted}) when is_map(submitted) do
    Enum.reduce(@feature_keys, features, fn key, acc ->
      case Map.fetch(submitted, key) do
        {:ok, value} -> Map.put(acc, key, value == "true")
        :error -> acc
      end
    end)
  end

  defp put_features(features, _params), do: features

  # A features map can hold `"true"` strings (an import, an older client),
  # not only booleans; both count as on.
  defp feature_on?(value), do: value in [true, "true"]

  # Every security decision reads the LIVE scope, never the mount-time `@mode`.
  defp manage_all?(socket), do: Policy.manage_all?(socket.assigns[:phoenix_kit_current_scope])

  # The owner card is offered at mount (`@mode == :all`) and its pick is
  # honoured only while the live scope still holds `manage_all`.
  defp owner_card?(socket), do: socket.assigns.mode == :all and manage_all?(socket)

  # A new location's owner: the picked owner (or nil = global) for a
  # site-wide manager who was offered the owner card, otherwise the user's
  # organization when they belong to one (so teammates share it), else the
  # user (`Policy.new_owner_uuid/1`).
  defp owner_opts(socket) do
    if owner_card?(socket) do
      [owner_uuid: socket.assigns.owner && socket.assigns.owner.uuid]
    else
      [owner_uuid: Policy.new_owner_uuid(socket.assigns[:phoenix_kit_current_scope])]
    end
  end

  defp photo_selection(data) when is_map(data) do
    valid_uuids(
      List.wrap(data["featured_image_uuid"]) ++ List.wrap(data["additional_photo_uuids"])
    )
  end

  defp photo_selection(_data), do: []

  # The files card hides and refuses both the staged gallery and the gallery
  # last saved. A staged removal stays out of the files list until save.
  defp gallery_uuids(%{photos: photos, location: location}) do
    valid_uuids(List.wrap(photos) ++ photo_selection(location && location.data))
  end

  defp valid_uuids(uuids) do
    uuids
    |> List.wrap()
    |> Enum.filter(&match?({:ok, _}, Ecto.UUID.cast(&1)))
    |> Enum.uniq()
  end

  defp put_photo_selection(params, socket) do
    photos =
      if manage_all?(socket),
        do: valid_uuids(socket.assigns.photos),
        else: photo_selection(socket.assigns.location.data)

    data = Map.drop(params["data"], ["featured_image_uuid", "additional_photo_uuids"])

    data =
      case photos do
        [] ->
          data

        [cover] ->
          Map.put(data, "featured_image_uuid", cover)

        [cover | others] ->
          Map.merge(data, %{"featured_image_uuid" => cover, "additional_photo_uuids" => others})
      end

    Map.put(params, "data", data)
  end

  defp drop_admin_only_params(params, socket) do
    if manage_all?(socket), do: params, else: Map.delete(params, "notes")
  end

  # Core's paginated user list rather than `Auth.search_users/1`: that one
  # answers nothing under two characters and returns neither the account type
  # nor an organization's name. An empty query is the picker's browse mode
  # (the newest accounts), so a small install can pick without typing.
  defp search_owners(query, limit) do
    limit = owner_search_limit(limit)

    %{users: users, total_count: total} =
      Auth.list_users_paginated(search: String.trim(query), page: 1, page_size: limit)

    {Enum.map(users, &owner_info/1), total > limit}
  rescue
    error ->
      Logger.error("Owner search failed: #{inspect(error)}")
      {[], false}
  end

  defp owner_search_limit(limit) when is_integer(limit), do: limit |> max(1) |> min(50)
  defp owner_search_limit(_limit), do: 10

  # Translatable feature labels. Each literal string is picked up by
  # `mix gettext.extract` (run in this repo). Falls back to the raw key so
  # unknown feature keys render *something* instead of crashing.
  defp feature_label("wheelchair_accessible"), do: gettext("Wheelchair Accessible")
  defp feature_label("elevator"), do: gettext("Elevator")
  defp feature_label("parking"), do: gettext("Parking")
  defp feature_label("public_transport"), do: gettext("Public Transport Nearby")
  defp feature_label("loading_dock"), do: gettext("Loading Dock")
  defp feature_label("air_conditioning"), do: gettext("Air Conditioning")
  defp feature_label("wifi"), do: gettext("Wi-Fi")
  defp feature_label("restrooms"), do: gettext("Restrooms")
  defp feature_label("security"), do: gettext("24/7 Security")
  defp feature_label("cctv"), do: gettext("CCTV")
  defp feature_label(key), do: key

  # The geocoder answered `:not_found` for the address the row holds now
  # (`geocode_miss`) while the row has coordinates: they were not looked up
  # from this address (kept from an earlier one, or typed by hand), so the
  # form says so rather than clearing them. Manual and geocoded coordinates
  # are not told apart, which is why they are never dropped.
  defp coordinates_unverified?(:edit, %Location{} = location) do
    not is_nil(location.latitude) and not is_nil(location.longitude) and
      is_binary(location.geocode_miss) and
      location.geocode_miss == PhoenixKitLocations.Geocoding.address_fingerprint(location)
  end

  defp coordinates_unverified?(_action, _location), do: false

  defp coordinates_hint do
    if PhoenixKitLocations.Geocoder.on_save?() do
      gettext("Decimal degrees. Leave blank to look them up from the address after saving.")
    else
      gettext("Decimal degrees (WGS 84), for maps and distance search. Optional.")
    end
  end
end
