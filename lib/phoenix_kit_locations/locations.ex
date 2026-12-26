defmodule PhoenixKitLocations.Locations do
  @moduledoc """
  Context module for managing locations and location types.

  Locations and types have a many-to-many relationship via a join table,
  so a location can be both a "Showroom" and "Storage" at the same time.

  Both locations and types use hard-delete only (simple reference data).

  ## Activity logging

  Every mutating function accepts `opts \\ []`. When `actor_uuid:` is
  present in opts, the mutation is logged via `PhoenixKit.Activity.log/3`
  under the `"locations"` module key. Logging failures never crash the
  primary operation — core logs them and returns them.

  ## Usage from IEx

      alias PhoenixKitLocations.Locations

      # Types
      {:ok, showroom} = Locations.create_location_type(%{name: "Showroom"})
      {:ok, storage} = Locations.create_location_type(%{name: "Storage"})

      # Locations
      {:ok, loc} = Locations.create_location(%{name: "HQ", address_line_1: "123 Main St"})

      # Assign types
      {:ok, _} = Locations.sync_location_types(loc.uuid, [showroom.uuid, storage.uuid])

      # Or add/remove individually
      {:ok, _} = Locations.add_location_type(loc.uuid, showroom.uuid)
      {:ok, _} = Locations.remove_location_type(loc.uuid, storage.uuid)

      # Query
      Locations.list_locations(type_uuid: showroom.uuid)
      Locations.count_locations()
      Locations.get_location_by(:name, "HQ")
  """

  import Ecto.Query, warn: false

  require Logger

  alias PhoenixKitLocations.Distance
  alias PhoenixKitLocations.Geo
  alias PhoenixKitLocations.Geocoder
  alias PhoenixKitLocations.Geocoding
  alias PhoenixKitLocations.Schemas.{Location, LocationType, LocationTypeAssignment}

  @type opts :: keyword()
  @type status_filter :: [status: String.t()]
  @typedoc "`owner_uuid:` filter value — an owner's uuid, `nil` (unowned only) or `:any` (owned by anyone)."
  @type owner_filter :: String.t() | [String.t()] | nil | :any
  @typedoc "`near:` filter — a point in decimal degrees and a radius in kilometres."
  @type near_filter :: {number() | Decimal.t(), number() | Decimal.t(), number()}
  @type list_locations_opts :: [
          status: String.t(),
          type_uuid: String.t(),
          owner_uuid: owner_filter(),
          near: near_filter()
        ]

  defp repo, do: PhoenixKit.RepoHelper.repo()

  # ═══════════════════════════════════════════════════════════════════
  # Location Types
  # ═══════════════════════════════════════════════════════════════════

  @doc """
  Lists all location types, ordered by name.

  ## Options

    * `:status` — filter by status (e.g. `"active"`, `"inactive"`).
  """
  @spec list_location_types(status_filter) :: [LocationType.t()]
  def list_location_types(opts \\ []) do
    query = from(t in LocationType, order_by: [asc: :name])

    query =
      case Keyword.get(opts, :status) do
        nil -> query
        status -> where(query, [t], t.status == ^status)
      end

    repo().all(query)
  end

  @doc "Fetches a location type by UUID. Returns `nil` if missing or malformed."
  @spec get_location_type(String.t()) :: LocationType.t() | nil
  def get_location_type(uuid) do
    case Ecto.UUID.cast(uuid) do
      {:ok, uuid} -> repo().get(LocationType, uuid)
      :error -> nil
    end
  end

  @doc """
  Fetches a location type by name (case-sensitive). Returns `nil` if not found.

  Names are not unique: when several types share the name, the first created
  one is returned.
  """
  @spec get_location_type_by_name(String.t()) :: LocationType.t() | nil
  def get_location_type_by_name(name) do
    from(t in LocationType,
      where: t.name == ^name,
      order_by: [asc: t.inserted_at, asc: t.uuid],
      limit: 1
    )
    |> repo().one()
  end

  @doc "Returns the total count of location types."
  @spec count_location_types(status_filter) :: non_neg_integer()
  def count_location_types(opts \\ []) do
    query = from(t in LocationType, select: count(t.uuid))

    query =
      case Keyword.get(opts, :status) do
        nil -> query
        status -> where(query, [t], t.status == ^status)
      end

    repo().one(query)
  end

  @doc "Creates a location type. Required: `:name`. Optional: `:description`, `:status`, `:data`."
  @spec create_location_type(map(), opts) ::
          {:ok, LocationType.t()} | {:error, Ecto.Changeset.t()}
  def create_location_type(attrs, opts \\ []) do
    %LocationType{}
    |> LocationType.changeset(attrs)
    |> repo().insert()
    |> log_activity("location_type.created", "location_type", opts, &type_metadata/1)
  end

  @doc """
  Updates a location type with the given attributes. Returns
  `{:error, :location_type_not_found}` if deleted since the caller loaded it.
  """
  @spec update_location_type(LocationType.t(), map(), opts) ::
          {:ok, LocationType.t()} | {:error, Ecto.Changeset.t() | :location_type_not_found}
  def update_location_type(%LocationType{} = location_type, attrs, opts \\ []) do
    repo().transaction(fn ->
      case lock_row(LocationType, location_type.uuid) do
        nil ->
          repo().rollback(:location_type_not_found)

        stored ->
          location_type
          |> with_stored_data(stored, attrs)
          |> LocationType.changeset(attrs)
          |> repo().update()
          |> ok_or_rollback()
      end
    end)
    |> log_activity("location_type.updated", "location_type", opts, &type_metadata/1)
  end

  @doc "Hard-deletes a location type. Cascades to type assignments (locations keep existing, just lose the link)."
  @spec delete_location_type(LocationType.t(), opts) ::
          {:ok, LocationType.t()} | {:error, Ecto.Changeset.t()}
  def delete_location_type(%LocationType{} = location_type, opts \\ []) do
    location_type
    |> repo().delete()
    |> log_activity("location_type.deleted", "location_type", opts, &type_metadata/1)
  end

  @doc "Returns an `Ecto.Changeset` for tracking location type changes."
  @spec change_location_type(LocationType.t(), map()) :: Ecto.Changeset.t()
  def change_location_type(%LocationType{} = location_type, attrs \\ %{}) do
    LocationType.changeset(location_type, attrs)
  end

  # ═══════════════════════════════════════════════════════════════════
  # Locations
  # ═══════════════════════════════════════════════════════════════════

  @doc """
  Lists all locations, ordered by name, with their types preloaded.

  ## Options

    * `:status` — filter by status (e.g. `"active"`, `"inactive"`).
    * `:type_uuid` — filter to only locations that have this type assigned.
    * `:owner_uuid` — ownership filter. A user uuid returns only that owner's
      locations; a list of uuids returns locations owned by any of them (for
      example a person and their organization, `Policy.owner_uuids/1`; an
      empty list returns nothing); `nil` returns only unowned (global) locations; `:any` returns
      every owned location. **Omitting the option returns every location**,
      owned or not — so a tenant-facing caller must always pass it. A `nil`
      that reaches this option by mistake fails closed (global rows only),
      never open.
    * `:near` — `{latitude, longitude, radius_km}`: only locations with
      coordinates within `radius_km` (great-circle, the same haversine as
      `PhoenixKitLocations.Distance`), ordered nearest first instead of by
      name. Locations without coordinates are left out.

  All filters compose.
  """
  @spec list_locations(list_locations_opts) :: [Location.t()]
  def list_locations(opts \\ []) do
    query =
      case Keyword.get(opts, :near) do
        nil ->
          from(l in Location, order_by: [asc: :name], preload: [:location_types])

        near ->
          from(l in Location, preload: [:location_types]) |> filter_near(near)
      end

    query =
      case Keyword.get(opts, :status) do
        nil -> query
        status -> where(query, [l], l.status == ^status)
      end

    query =
      case Keyword.get(opts, :type_uuid) do
        nil ->
          query

        type_uuid ->
          from(l in query,
            join: a in LocationTypeAssignment,
            on: a.location_uuid == l.uuid,
            where: a.location_type_uuid == ^type_uuid
          )
      end

    query
    |> filter_owner(opts)
    |> repo().all()
  end

  @doc """
  Fetches a location by UUID with types preloaded. Returns `nil` if missing or
  malformed.
  """
  @spec get_location(String.t()) :: Location.t() | nil
  def get_location(uuid) do
    with {:ok, uuid} <- Ecto.UUID.cast(uuid),
         %Location{} = location <- repo().get(Location, uuid) do
      repo().preload(location, :location_types)
    else
      _ -> nil
    end
  end

  @doc """
  Fetches a location by UUID only when it belongs to `owner_uuid` (one uuid, or
  a list meaning any of them), with types preloaded. Returns `nil` when the
  location does not exist, belongs to someone else, is unowned, or the uuids
  are malformed or empty.

  This is the lookup for anything tenant-facing: a user-supplied uuid never
  resolves to another owner's location.
  """
  @spec get_location_for_owner(String.t() | nil, String.t() | [String.t()] | nil) ::
          Location.t() | nil
  def get_location_for_owner(uuid, owner_uuid) when is_binary(uuid) and is_binary(owner_uuid),
    do: get_location_for_owner(uuid, [owner_uuid])

  def get_location_for_owner(uuid, owner_uuids) when is_binary(uuid) and is_list(owner_uuids) do
    owners =
      for owner <- owner_uuids, is_binary(owner), {:ok, cast} <- [Ecto.UUID.cast(owner)], do: cast

    with {:ok, uuid} <- Ecto.UUID.cast(uuid),
         [_ | _] <- owners,
         %Location{} = location <-
           repo().one(from(l in Location, where: l.uuid == ^uuid and l.owner_uuid in ^owners)) do
      repo().preload(location, :location_types)
    else
      _ -> nil
    end
  end

  def get_location_for_owner(_uuid, _owner_uuid), do: nil

  @doc """
  Fetches a location by a field value. Returns `nil` if not found.

  Only safe field names are accepted — unknown fields raise `ArgumentError`.
  None of them is unique (two owners can each have a "Main Office"): when
  several locations match, the first created one is returned.

  ## Examples

      Locations.get_location_by(:name, "Main Office")
      Locations.get_location_by(:email, "hq@example.com")
  """
  @spec get_location_by(:name | :email | :phone, String.t()) :: Location.t() | nil
  def get_location_by(field, value) when field in [:name, :email, :phone] do
    query =
      from(l in Location,
        where: field(l, ^field) == ^value,
        order_by: [asc: l.inserted_at, asc: l.uuid],
        limit: 1
      )

    case repo().one(query) do
      nil -> nil
      location -> repo().preload(location, :location_types)
    end
  end

  @doc """
  Returns the total count of locations.

  Accepts `:status` and `:owner_uuid` with the same meaning as
  `list_locations/1`.
  """
  @spec count_locations(status: String.t(), owner_uuid: owner_filter()) :: non_neg_integer()
  def count_locations(opts \\ []) do
    query = from(l in Location, select: count(l.uuid))

    query =
      case Keyword.get(opts, :status) do
        nil -> query
        status -> where(query, [l], l.status == ^status)
      end

    query
    |> filter_owner(opts)
    |> repo().one()
  end

  @doc false
  # The geocode backfill's candidates (`Geocoding.enqueue_missing/1`): rows
  # without coordinates, narrowed by `:owner_uuid` / `:status` like
  # `list_locations/1`, filtered in SQL and without the types preload, so a
  # backfill over many rows never loads every location and its types.
  @spec list_locations_without_coordinates(keyword()) :: [Location.t()]
  def list_locations_without_coordinates(opts \\ []) do
    query = from(l in Location, where: is_nil(l.latitude) or is_nil(l.longitude))

    query =
      case Keyword.get(opts, :status) do
        nil -> query
        status -> where(query, [l], l.status == ^status)
      end

    query
    |> filter_owner(opts)
    |> repo().all()
  end

  @doc """
  Creates a location.

  Required: `:name`. Optional: `:description`, `:public_notes`, `:address_line_1`,
  `:address_line_2`, `:city`, `:state`, `:postal_code`, `:country`, `:phone`,
  `:email`, `:website`, `:notes`, `:status`, `:features`, `:data`.

  The owner never comes from `attrs`, even when they carry an `owner_uuid`
  key: pass `owner_uuid:` in `opts` (a `phoenix_kit_users` uuid, or `nil` for
  a global location). A form that forwards browser params therefore cannot
  assign the new location to somebody else.
  """
  @spec create_location(map(), opts) :: {:ok, Location.t()} | {:error, Ecto.Changeset.t()}
  def create_location(attrs, opts \\ []) do
    changeset = %Location{} |> Location.changeset(attrs) |> maybe_put_owner(opts)
    geocode? = geocode_on_save?(changeset, %Location{}, Ecto.Changeset.apply_changes(changeset))

    changeset
    |> repo().insert()
    |> log_activity("location.created", "location", opts, &location_metadata/1)
    |> then(fn result -> maybe_enqueue_geocode(result, geocode? && result, opts) end)
  end

  @doc """
  Updates a location with the given attributes. Never changes the owner — see
  `set_location_owner/3`. A location deleted since the caller loaded it comes
  back as `{:error, :location_not_found}`.

  Pass `preserve_photos: true` in `opts` when the saver didn't edit the photo
  gallery (e.g. every owner-scoped form): the stored `featured_image_uuid` /
  `additional_photo_uuids`, read under the row lock, then win over the attrs'
  copy, so a form opened before another editor changed the gallery can't
  clobber the newer selection.
  """
  @spec update_location(Location.t(), map(), opts) ::
          {:ok, Location.t()} | {:error, Ecto.Changeset.t() | :location_not_found}
  def update_location(%Location{} = location, attrs, opts \\ []) do
    repo().transaction(fn ->
      case lock_row(Location, location.uuid) do
        # Refused rather than raised as a stale update.
        nil ->
          repo().rollback(:location_not_found)

        stored ->
          attrs =
            attrs
            |> keep_folder_pointer(stored)
            |> preserve_photos(stored, Keyword.get(opts, :preserve_photos, false))

          changeset =
            location
            |> with_stored_data(stored, attrs)
            |> Location.changeset(attrs, stored)

          # The changeset is built on the caller's struct, so `changes` is
          # measured against the caller's copy, and a field it left alone
          # keeps the LOCKED row's value in the database. What the row holds
          # after this save is therefore the locked row plus the changes —
          # never `apply_changes/1`, which would read a field another
          # session saved since the caller loaded its copy as the caller's
          # older value (and enqueue a job whose fingerprint and expected
          # coordinates match no row, so it is always cancelled as stale).
          saved = Map.merge(stored, changeset.changes)
          geocode_target = geocode_on_save?(changeset, stored, saved) && saved

          changeset
          |> repo().update()
          |> ok_or_rollback()
          |> with_row_coordinates(saved)
          |> then(&{&1, geocode_target})
      end
    end)
    |> case do
      {:ok, {record, geocode_target}} ->
        {:ok, record}
        |> log_activity("location.updated", "location", opts, &location_metadata/1)
        |> maybe_enqueue_geocode(geocode_target && {:ok, geocode_target}, opts)

      error ->
        log_activity(error, "location.updated", "location", opts, &location_metadata/1)
    end
  end

  # The coordinates the row holds after the save, not the caller's copy's:
  # a job may have written them since the caller loaded its struct.
  defp with_row_coordinates(record, saved),
    do: %{record | latitude: saved.latitude, longitude: saved.longitude}

  defp lock_geocode_target(uuid, expect) do
    case lock_row(Location, uuid) do
      nil -> repo().rollback(:location_not_found)
      row -> if Geocoding.current?(row, expect), do: row, else: repo().rollback(:stale)
    end
  end

  defp write_coordinates(row, coords) do
    row
    |> Location.coordinates_changeset(coords)
    # Found now: any remembered miss is over.
    |> Ecto.Changeset.put_change(:geocode_miss, nil)
    |> repo().update()
    |> ok_or_rollback()
  end

  @doc false
  # Remembers that the geocoder found nothing for the address `expect` was
  # taken from (`Geocoding.geocode_now/2` on `:not_found`), under the row
  # lock and only while the row still has that address and those
  # coordinates. `:ok` either way: a stale miss is simply not recorded.
  @spec record_geocode_miss(String.t(), map()) :: :ok
  def record_geocode_miss(uuid, %{fingerprint: fingerprint} = expect) do
    # Never `rollback/1` here: inside a host's own transaction a rolled-back
    # nested one would doom the host's work for a mere hint.
    _ =
      repo().transaction(fn ->
        uuid |> lock_row_for(Location) |> put_miss(expect, fingerprint)
      end)

    :ok
  end

  defp lock_row_for(uuid, schema), do: lock_row(schema, uuid)

  defp put_miss(%Location{} = row, expect, fingerprint) do
    if Geocoding.current?(row, expect),
      do: row |> Ecto.Changeset.change(geocode_miss: fingerprint) |> repo().update()
  end

  defp put_miss(nil, _expect, _fingerprint), do: nil

  # ── Geocoding on save (opt-in, see `PhoenixKitLocations.Geocoder`) ──

  # A save geocodes when the host opted in, the same save did not type
  # coordinates (typed coordinates win; clearing them is not typing), and
  # either the address changed (`before` → `saved`, the row before and after
  # the save) or the row is left without coordinates — the form's "leave
  # blank to look them up" promise, which also covers a location saved
  # before a geocoder was configured — unless the geocoder already answered
  # `:not_found` for this very address (`geocode_miss`): then blank stays
  # blank until the address changes. `Geocoding.enqueue/2` still skips a
  # row with no usable address, and the job's uniqueness keeps repeated
  # saves from queueing it twice.
  defp geocode_on_save?(%Ecto.Changeset{valid?: true, changes: changes}, before, saved) do
    typed? = Map.get(changes, :latitude) != nil or Map.get(changes, :longitude) != nil

    # The flag first: with geocoding off (the default) a save never hashes
    # an address.
    not typed? and Geocoder.on_save?() and address_needs_geocode?(changes, before, saved)
  end

  defp geocode_on_save?(_changeset, _before, _saved), do: false

  defp address_needs_geocode?(changes, before, saved) do
    fingerprint = Geocoding.address_fingerprint(saved)
    blank? = is_nil(saved.latitude) or is_nil(saved.longitude)
    # Cleared in this very save: the user asks for a look-up, miss or not.
    cleared? = Map.has_key?(changes, :latitude) or Map.has_key?(changes, :longitude)

    Geocoding.address_fingerprint(before) != fingerprint or
      (blank? and (cleared? or saved.geocode_miss != fingerprint))
  end

  # `target` is the saved row (`{:ok, %Location{}}`) to geocode, or a falsy
  # value when this save does not geocode. The save's own result is
  # returned unchanged either way.
  defp maybe_enqueue_geocode(result, {:ok, %Location{} = target}, opts) do
    _ = Geocoding.enqueue(target, Keyword.take(opts, [:actor_uuid]))
    result
  end

  defp maybe_enqueue_geocode(result, _target, _opts), do: result

  @doc false
  # The geocode write (`Geocoding.geocode_now/2`): under the row lock, only
  # when the row still matches `expect` (address fingerprint + the
  # coordinates it had when the geocode started), else `{:error, :stale}`.
  @spec write_geocoded_coordinates(String.t(), map(), map(), opts) ::
          {:ok, Location.t()}
          | {:error, :stale | :location_not_found | Ecto.Changeset.t()}
  def write_geocoded_coordinates(uuid, coords, expect, opts \\ []) do
    repo().transaction(fn ->
      uuid |> lock_geocode_target(expect) |> write_coordinates(coords)
    end)
    |> log_activity(
      "location.geocoded",
      "location",
      Keyword.put_new(opts, :mode, "auto"),
      &location_metadata/1
    )
  end

  # A form that didn't edit photos (including every owner-scoped form) keeps
  # the current selection even if another editor changed it after mount.
  # `data` arrives as `"data"` from a form and as `:data` from Elixir.
  defp preserve_photos(attrs, stored, true) do
    keys = ~w(featured_image_uuid additional_photo_uuids)
    stored_photos = Map.take(stored.data || %{}, keys)

    Enum.reduce(["data", :data], attrs, fn key, acc ->
      case acc do
        %{^key => %{} = data} ->
          Map.put(acc, key, Map.merge(Map.drop(data, keys), stored_photos))

        _ ->
          acc
      end
    end)
  end

  defp preserve_photos(attrs, _stored, _preserve?), do: attrs

  @doc false
  # A record's files folder is claimed outside its form, and written the
  # moment it is claimed (`ResourceFolders.write_pointer/4`) — possibly
  # from another session after this form was opened — while the form saves
  # `data` whole, with the pointer as it was when the form opened. So a
  # stored pointer always wins (read under the row's lock, so a claim
  # cannot land in between): dropping or replacing it would leave the
  # claimed folder unclaimed, for a same-named record to adopt. Only a
  # record with none takes the form's.
  @spec keep_folder_pointer(map(), map() | nil) :: map()
  def keep_folder_pointer(attrs, %{data: %{"files_folder_uuid" => folder}})
      when is_binary(folder) do
    Enum.reduce(["data", :data], attrs, fn key, acc ->
      case acc do
        %{^key => %{} = data} ->
          Map.put(acc, key, Map.put(data, "files_folder_uuid", folder))

        _ ->
          acc
      end
    end)
  end

  def keep_folder_pointer(attrs, _stored), do: attrs

  @doc false
  # An update whose attrs carry no `data` starts from the locked row's
  # `data`, not the caller's copy: the schema changesets rewrite `data` even
  # then (`PhoenixKitLocations.TranslatedData` keeps the main-language entry
  # in step with a renamed column), and a copy loaded before another session
  # claimed a folder or saved a translation would write it back without
  # them. Attrs that carry `data` (a form save) keep the caller's copy as the
  # base, so a `data` the form left as it found it is still no change and
  # does not overwrite what another session wrote since.
  @spec with_stored_data(struct(), struct(), map()) :: struct()
  def with_stored_data(record, %{data: data}, attrs) do
    if Map.has_key?(attrs, "data") or Map.has_key?(attrs, :data),
      do: record,
      else: %{record | data: data}
  end

  @doc false
  @spec lock_row(module(), String.t()) :: struct() | nil
  def lock_row(schema, uuid),
    do: repo().one(from(r in schema, where: r.uuid == ^uuid, lock: "FOR UPDATE"))

  defp ok_or_rollback({:ok, record}), do: record
  defp ok_or_rollback({:error, changeset}), do: repo().rollback(changeset)

  @doc "Hard-deletes a location. Cascades to type assignments."
  @spec delete_location(Location.t(), opts) :: {:ok, Location.t()} | {:error, Ecto.Changeset.t()}
  def delete_location(%Location{} = location, opts \\ []) do
    location
    |> repo().delete()
    |> log_activity("location.deleted", "location", opts, &location_metadata/1)
  end

  @doc "Returns an `Ecto.Changeset` for tracking location changes."
  @spec change_location(Location.t(), map()) :: Ecto.Changeset.t()
  def change_location(%Location{} = location, attrs \\ %{}) do
    Location.changeset(location, attrs)
  end

  @doc """
  Sets or clears a location's owner. `owner_uuid` is a `phoenix_kit_users`
  uuid (a person or an organization account), or `nil` to make the location
  global.

  Logs `location.owner_changed` (`owner_from` / `owner_to`) when the owner
  actually changes. Setting the current owner again is a no-op: it returns
  `{:ok, location}` with no write and no log entry. An unknown user or a
  malformed uuid comes back as `{:error, changeset}` with an `:owner_uuid`
  error.
  """
  @spec set_location_owner(Location.t(), String.t() | nil, opts) ::
          {:ok, Location.t()} | {:error, Ecto.Changeset.t()}
  def set_location_owner(%Location{} = location, owner_uuid, opts \\ []) do
    changeset = Location.owner_changeset(location, owner_uuid)

    if changeset.valid? and changeset.changes == %{} do
      {:ok, location}
    else
      changeset
      |> repo().update()
      |> log_activity("location.owner_changed", "location", opts, fn updated ->
        %{
          "name" => updated.name,
          "owner_from" => location.owner_uuid,
          "owner_to" => updated.owner_uuid
        }
      end)
    end
  end

  # ═══════════════════════════════════════════════════════════════════
  # Location ↔ Type linking (many-to-many)
  # ═══════════════════════════════════════════════════════════════════

  @doc "Returns a list of type UUIDs linked to a location."
  @spec linked_type_uuids(String.t()) :: [String.t()]
  def linked_type_uuids(location_uuid) do
    from(a in LocationTypeAssignment,
      where: a.location_uuid == ^location_uuid,
      select: a.location_type_uuid
    )
    |> repo().all()
  end

  @doc "Returns a list of `LocationType` structs linked to a location."
  @spec linked_types(String.t()) :: [LocationType.t()]
  def linked_types(location_uuid) do
    from(t in LocationType,
      join: a in LocationTypeAssignment,
      on: a.location_type_uuid == t.uuid,
      where: a.location_uuid == ^location_uuid,
      order_by: [asc: t.name]
    )
    |> repo().all()
  end

  @doc """
  Syncs the type assignments for a location (full replace).

  Replaces all existing assignments with the given list of type UUIDs.
  Wrapped in a transaction for atomicity — if any insert fails, all
  changes are rolled back (existing assignments preserved).

  Logs `location.types_synced` only when the assignment set actually
  changed; a no-op sync is silent.
  """
  @spec sync_location_types(String.t(), [String.t()], opts) ::
          {:ok, :synced | :unchanged} | {:error, :type_assignment_failed}
  def sync_location_types(location_uuid, type_uuids, opts \\ []) do
    before_set = MapSet.new(linked_type_uuids(location_uuid))
    after_set = MapSet.new(type_uuids)

    if MapSet.equal?(before_set, after_set) do
      {:ok, :unchanged}
    else
      result =
        repo().transaction(fn ->
          from(a in LocationTypeAssignment, where: a.location_uuid == ^location_uuid)
          |> repo().delete_all()

          now = DateTime.utc_now() |> DateTime.truncate(:second)
          # The set, not the caller's list: a repeated uuid would hit the
          # unique (location, type) index.
          Enum.each(after_set, &insert_type_assignment!(location_uuid, &1, now))
          :synced
        end)

      case result do
        {:ok, :synced} ->
          maybe_log_activity("location.types_synced", "location", location_uuid, opts, %{
            "types_from" => MapSet.to_list(before_set),
            "types_to" => MapSet.to_list(after_set)
          })

          {:ok, :synced}

        {:error, reason} ->
          maybe_log_activity("location.types_synced", "location", location_uuid, opts, %{
            "db_pending" => true,
            "reason" => inspect(reason),
            "types_from" => MapSet.to_list(before_set),
            "types_to" => MapSet.to_list(after_set)
          })

          {:error, reason}
      end
    end
  end

  defp insert_type_assignment!(location_uuid, type_uuid, now) do
    changeset =
      LocationTypeAssignment.changeset(%LocationTypeAssignment{}, %{
        location_uuid: location_uuid,
        location_type_uuid: type_uuid,
        inserted_at: now,
        updated_at: now
      })

    case repo().insert(changeset) do
      {:ok, _} ->
        :ok

      {:error, %Ecto.Changeset{} = cs} ->
        Logger.error(
          "Failed to assign type #{type_uuid} to location #{location_uuid} (error count: #{length(cs.errors)})"
        )

        repo().rollback(:type_assignment_failed)
    end
  end

  @doc """
  Adds a single type to a location. No-op if already assigned.

  Returns `{:ok, assignment}` or `{:error, changeset}`.
  """
  @spec add_location_type(String.t(), String.t(), opts) ::
          {:ok, LocationTypeAssignment.t()} | {:error, Ecto.Changeset.t()}
  def add_location_type(location_uuid, type_uuid, opts \\ []) do
    existing =
      from(a in LocationTypeAssignment,
        where: a.location_uuid == ^location_uuid and a.location_type_uuid == ^type_uuid
      )
      |> repo().one()

    if existing do
      {:ok, existing}
    else
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      result =
        %LocationTypeAssignment{}
        |> LocationTypeAssignment.changeset(%{
          location_uuid: location_uuid,
          location_type_uuid: type_uuid,
          inserted_at: now,
          updated_at: now
        })
        |> repo().insert()

      case result do
        {:ok, _assignment} = ok ->
          maybe_log_activity("location.type_added", "location", location_uuid, opts, %{
            "type_uuid" => type_uuid
          })

          ok

        {:error, %Ecto.Changeset{} = changeset} = error ->
          maybe_log_activity("location.type_added", "location", location_uuid, opts, %{
            "db_pending" => true,
            "type_uuid" => type_uuid,
            "error_fields" =>
              changeset.errors |> Enum.map(fn {field, _} -> to_string(field) end) |> Enum.uniq()
          })

          error

        error ->
          error
      end
    end
  end

  @doc """
  Removes a single type from a location. No-op if not assigned.

  Returns `{:ok, count}` where count is 0 or 1.
  """
  @spec remove_location_type(String.t(), String.t(), opts) :: {:ok, 0 | 1}
  def remove_location_type(location_uuid, type_uuid, opts \\ []) do
    {count, _} =
      from(a in LocationTypeAssignment,
        where: a.location_uuid == ^location_uuid and a.location_type_uuid == ^type_uuid
      )
      |> repo().delete_all()

    if count > 0 do
      maybe_log_activity("location.type_removed", "location", location_uuid, opts, %{
        "type_uuid" => type_uuid
      })
    end

    {:ok, count}
  end

  @doc "Returns true if the location has the given type assigned."
  @spec has_type?(String.t(), String.t()) :: boolean()
  def has_type?(location_uuid, type_uuid) do
    query =
      from(a in LocationTypeAssignment,
        where: a.location_uuid == ^location_uuid and a.location_type_uuid == ^type_uuid,
        select: true
      )

    repo().one(query) == true
  end

  # ═══════════════════════════════════════════════════════════════════
  # Duplicate address detection
  # ═══════════════════════════════════════════════════════════════════

  @doc """
  Finds locations with the same address_line_1, city, and postal_code, and the
  same country when one is given.

  Returns a list of matching locations, excluding the given `exclude_uuid`.
  Only checks if address_line_1 is non-empty. Returns `[]` on any error
  (with the error logged — treated as a soft-fail so the form still saves).

  ## Options

    * `:owner_uuid` — same meaning as in `list_locations/1`; omitted checks
      every location. Tenant-facing pages pass the current user's uuid, so the
      warning can never name another owner's location.
    * `:country` — a country code (or a legacy country name). A stored country
      matches by code or name, and a stored location with no country counts as
      a match, so rows saved before countries were chosen are still caught.
  """
  @spec find_similar_addresses(
          String.t() | nil,
          String.t() | nil,
          String.t() | nil,
          String.t() | nil,
          owner_uuid: owner_filter(),
          country: String.t() | nil
        ) :: [map()]
  def find_similar_addresses(address_line_1, city, postal_code, exclude_uuid \\ nil, opts \\ []) do
    address_line_1 = (address_line_1 || "") |> String.trim()
    city = (city || "") |> String.trim()
    postal_code = (postal_code || "") |> String.trim()

    if address_line_1 == "" do
      []
    else
      query =
        from(l in Location,
          where:
            fragment("LOWER(TRIM(?))", l.address_line_1) ==
              ^String.downcase(address_line_1) and
              fragment("LOWER(TRIM(COALESCE(?, '')))", l.city) ==
                ^String.downcase(city) and
              fragment("LOWER(TRIM(COALESCE(?, '')))", l.postal_code) ==
                ^String.downcase(postal_code),
          select: %{uuid: l.uuid, name: l.name, address_line_1: l.address_line_1, city: l.city},
          limit: 5
        )

      query =
        if exclude_uuid,
          do: where(query, [l], l.uuid != ^exclude_uuid),
          else: query

      query
      |> filter_owner(opts)
      |> filter_country(Keyword.get(opts, :country))
      |> repo().all()
    end
  rescue
    error ->
      Logger.warning("find_similar_addresses failed: #{Exception.message(error)}")
      []
  end

  # ═══════════════════════════════════════════════════════════════════
  # Ownership helpers
  # ═══════════════════════════════════════════════════════════════════

  # `Keyword.fetch/2`, not `Keyword.get/2`: an omitted option means "no
  # filter", while an explicit `nil` means "unowned only".
  defp filter_country(query, country) do
    case Geo.country_aliases(country) do
      [] ->
        query

      aliases ->
        where(
          query,
          [l],
          fragment("LOWER(TRIM(COALESCE(?, ''))) = ANY(?)", l.country, ^aliases) or
            fragment("TRIM(COALESCE(?, '')) = ''", l.country)
        )
    end
  end

  defp filter_owner(query, opts) do
    case Keyword.fetch(opts, :owner_uuid) do
      :error ->
        query

      {:ok, nil} ->
        where(query, [l], is_nil(l.owner_uuid))

      {:ok, :any} ->
        where(query, [l], not is_nil(l.owner_uuid))

      {:ok, owner_uuid} when is_binary(owner_uuid) ->
        filter_owner(query, owner_uuid: [owner_uuid])

      # Malformed entries are dropped rather than raising inside the query; a
      # list with nothing valid left matches no rows.
      {:ok, owner_uuids} when is_list(owner_uuids) ->
        owners =
          for owner <- owner_uuids,
              is_binary(owner),
              {:ok, cast} <- [Ecto.UUID.cast(owner)],
              do: cast

        where(query, [l], l.owner_uuid in ^owners)

      # Any other value matches nothing: fail closed, never open.
      {:ok, _other} ->
        where(query, [_l], false)
    end
  end

  # 2r·asin(√(sin²(Δφ/2) + cos φ1 · cos φ2 · sin²(Δλ/2))), in float8.
  defmacrop haversine_km(lat1, lng1, lat2, lng2) do
    quote do
      fragment(
        "2 * 6371.0088 * asin(least(1, sqrt(power(sin(radians(?::float8 - ?::float8) / 2), 2) + cos(radians(?::float8)) * cos(radians(?::float8)) * power(sin(radians(?::float8 - ?::float8) / 2), 2))))",
        unquote(lat1),
        unquote(lat2),
        unquote(lat2),
        unquote(lat1),
        unquote(lng1),
        unquote(lng2)
      )
    end
  end

  # Great-circle distance in km between the row and a point, in SQL. The
  # bounding box (index-friendly on (latitude, longitude)) prefilters; the
  # haversine decides. `LEAST(1, …)` keeps float rounding out of ASIN's
  # domain. 6371.0088 km is the mean Earth radius `Distance` uses too.
  defp filter_near(query, {lat, lng, radius_km}) do
    {lat, lng} =
      Distance.coordinates({lat, lng}) ||
        raise ArgumentError, "near: expects a valid latitude and longitude"

    radius = to_float(radius_km)

    if is_nil(radius) or radius < 0 do
      raise ArgumentError, "near: expects a non-negative radius in kilometres"
    end

    {dlat, dlng} = bounding_box(lat, radius)

    query =
      from(l in query,
        where: not is_nil(l.latitude) and not is_nil(l.longitude),
        where: l.latitude >= ^(lat - dlat) and l.latitude <= ^(lat + dlat)
      )

    # Longitude prefilter on the wrapped angular difference (a circle that
    # reaches a pole or spans every meridian skips it; the antimeridian is
    # handled by the wrap).
    query =
      if dlng >= 180.0 do
        query
      else
        where(
          query,
          [l],
          fragment(
            "abs(mod((?::numeric - ?::numeric + 540), 360) - 180) <= ?::numeric",
            l.longitude,
            ^lng,
            ^dlng
          )
        )
      end

    from(l in query,
      where: haversine_km(l.latitude, l.longitude, ^lat, ^lng) <= ^radius,
      order_by: haversine_km(l.latitude, l.longitude, ^lat, ^lng),
      order_by: [asc: l.name]
    )
  end

  defp filter_near(_query, other) do
    raise ArgumentError,
          "near: expects {latitude, longitude, radius_km}, got #{inspect(other)}"
  end

  # Half-sizes in degrees of a box that contains every point within
  # `radius_km` of a centre at `lat`. Latitude: the angular radius. Longitude:
  # the widest meridian span of the circle, asin(sin d / cos φ), which is
  # reached not at the centre's latitude but poleward of it (d / cos φ, the
  # span at the centre's own latitude, is too narrow: at 60° N and 1000 km
  # it misses 0.2° on each side). A circle that reaches a pole contains all
  # longitudes. A small margin keeps float and numeric(9,6) rounding from
  # dropping a point on the edge; the haversine decides exactly.
  @box_margin_deg 1.0e-4
  @doc false
  @spec bounding_box(float(), float()) :: {float(), float()}
  def bounding_box(lat, radius_km) do
    d = radius_km / PhoenixKitLocations.Distance.earth_radius_km()
    dlat = d * 180 / :math.pi() + @box_margin_deg
    lat_rad = lat * :math.pi() / 180
    reaches_pole? = abs(lat) + dlat >= 90.0

    ratio =
      if reaches_pole?, do: 2.0, else: :math.sin(min(d, :math.pi() / 2)) / :math.cos(lat_rad)

    dlng =
      if reaches_pole? or ratio >= 1.0 or d >= :math.pi() / 2,
        do: 180.0,
        else: min(:math.asin(ratio) * 180 / :math.pi() + @box_margin_deg, 180.0)

    {dlat, dlng}
  end

  # A radius `Decimal.to_float/1` can't convert is not a radius: a NaN or
  # infinite one is refused (nil → ArgumentError above), one beyond a float's
  # range likewise, and one below the smallest float is zero.
  defp to_float(%Decimal{} = d) do
    if Decimal.inf?(d) or Decimal.nan?(d), do: nil, else: Decimal.to_float(d)
  rescue
    Decimal.Error -> if Decimal.lt?(Decimal.abs(d), 1), do: 0.0, else: nil
  end

  defp to_float(n) when is_integer(n), do: n * 1.0
  defp to_float(n) when is_float(n), do: n
  defp to_float(_), do: nil

  defp maybe_put_owner(changeset, opts) do
    case Keyword.fetch(opts, :owner_uuid) do
      {:ok, owner_uuid} -> Location.owner_changeset(changeset, owner_uuid)
      :error -> changeset
    end
  end

  # ═══════════════════════════════════════════════════════════════════
  # Activity logging helpers
  # ═══════════════════════════════════════════════════════════════════

  # Pipe-step: logs on {:ok, struct} with full metadata; on
  # {:error, changeset} logs a `db_pending: true` audit row so the
  # user-initiated action survives even when the primary write fails
  # (e.g. unique-constraint violation, FK rollback). Passes the
  # original tuple through unchanged.
  defp log_activity({:ok, %mod{} = record} = ok, action, resource_type, opts, metadata_fun)
       when is_function(metadata_fun, 1) do
    maybe_log_activity(
      action,
      resource_type,
      struct_uuid(record, mod),
      opts,
      metadata_fun.(record)
    )

    ok
  end

  defp log_activity(
         {:error, %Ecto.Changeset{} = changeset} = err,
         action,
         resource_type,
         opts,
         _metadata_fun
       ) do
    maybe_log_activity(
      action,
      resource_type,
      changeset_resource_uuid(changeset),
      opts,
      changeset_error_metadata(changeset)
    )

    err
  end

  defp log_activity({:error, _} = err, _action, _resource_type, _opts, _metadata_fun), do: err

  # Low-level: fire-and-forget log; core never raises, so it never crashes callers.
  defp maybe_log_activity(action, resource_type, resource_uuid, opts, metadata) do
    PhoenixKit.Activity.log("locations", action,
      mode: Keyword.get(opts, :mode, "manual"),
      actor_uuid: Keyword.get(opts, :actor_uuid),
      resource_type: resource_type,
      resource_uuid: resource_uuid,
      metadata: metadata
    )

    :ok
  end

  defp struct_uuid(record, _mod), do: Map.get(record, :uuid)

  # On {:error, changeset} the record may not have a UUID yet (insert
  # failed) — fall back to the changeset's data UUID, which exists
  # for updates and is `nil` for inserts.
  defp changeset_resource_uuid(%Ecto.Changeset{data: data}), do: Map.get(data, :uuid)

  # PII-safe changeset metadata: invalid field names + a db_pending
  # marker. Never includes the rejected values themselves — only the
  # field set + which fields had errors.
  defp changeset_error_metadata(%Ecto.Changeset{errors: errors}) do
    %{
      "db_pending" => true,
      "error_fields" => errors |> Enum.map(fn {field, _} -> to_string(field) end) |> Enum.uniq()
    }
  end

  defp location_metadata(%Location{} = l) do
    %{
      "name" => l.name,
      "city" => l.city,
      "status" => l.status,
      "owner_uuid" => l.owner_uuid
    }
  end

  defp type_metadata(%LocationType{} = t) do
    %{
      "name" => t.name,
      "status" => t.status
    }
  end

  @doc """
  Writes a `location.deleted` activity entry (`mode: "auto"`, metadata
  `"reason" => "owner_deleted"`) for every location `owner_uuid` owns.

  Called from `PhoenixKitLocations.before_user_delete/1`, before core deletes
  the user row and the `owner_uuid` foreign key cascades those locations (with
  their type assignments and space trees) away — the database cascade itself
  leaves no trace. Best-effort: never raises.
  """
  @spec log_owner_deletion(String.t() | nil) :: :ok
  def log_owner_deletion(owner_uuid) when is_binary(owner_uuid) do
    from(l in Location, where: l.owner_uuid == ^owner_uuid)
    |> repo().all()
    |> Enum.each(fn location ->
      maybe_log_activity(
        "location.deleted",
        "location",
        location.uuid,
        [mode: "auto"],
        Map.put(location_metadata(location), "reason", "owner_deleted")
      )
    end)

    :ok
  rescue
    error ->
      Logger.warning("[Locations] owner deletion logging failed: #{Exception.message(error)}")
      :ok
  end

  def log_owner_deletion(_owner_uuid), do: :ok

  @doc """
  Logs a module enable/disable toggle. Called from the `enable_system` /
  `disable_system` module lifecycle functions.
  """
  @spec log_module_toggle(:enabled | :disabled, opts) :: :ok
  def log_module_toggle(state, opts \\ []) when state in [:enabled, :disabled] do
    maybe_log_activity(
      "locations_module.#{state}",
      "module",
      nil,
      opts,
      %{"module_key" => "locations"}
    )
  end
end
