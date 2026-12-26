defmodule PhoenixKitLocations.Workers.GeocodeWorker do
  @moduledoc """
  Background geocode of one location (`PhoenixKitLocations.Geocoding`).

  Runs on the `:default` queue, which every Oban install runs. Args:
  `location_uuid`, the address `fingerprint` and the `latitude` /
  `longitude` the row had at enqueue time; the write is refused when any of
  them no longer matches the row (see the Geocoding moduledoc), and the job
  is then cancelled rather than retried. A deleted location, a removed
  geocoder or a provider `:not_found` also end the job; any other geocoder
  error is retried with Oban's backoff.

  An attempt is killed after 30 seconds (`timeout/1`), so a host geocoder
  with no timeout of its own cannot hold a `:default` slot for ever; set
  `config :phoenix_kit_locations, geocode_timeout: <ms>` to change it. A
  killed attempt is retried like any other error. A job already executing
  for the same key also counts as a duplicate, so re-saving an address
  while its geocode runs does not queue a second identical one.
  """

  use Oban.Worker,
    queue: :default,
    max_attempts: 5,
    unique: [
      period: :infinity,
      # The expected coordinates are part of the key: a job queued for the
      # same address while the row held other coordinates is a different
      # job (it would be cancelled as stale), never the same one.
      keys: [:location_uuid, :fingerprint, :latitude, :longitude],
      states: [:available, :scheduled, :executing, :retryable]
    ]

  alias PhoenixKitLocations.Geocoding
  alias PhoenixKitLocations.Locations

  @default_timeout 30_000

  @impl Oban.Worker
  def timeout(_job) do
    case Application.get_env(:phoenix_kit_locations, :geocode_timeout, @default_timeout) do
      ms when is_integer(ms) and ms > 0 -> ms
      _ -> @default_timeout
    end
  end

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"location_uuid" => uuid, "fingerprint" => fingerprint} = args}) do
    expect = %{
      fingerprint: fingerprint,
      latitude: Map.get(args, "latitude"),
      longitude: Map.get(args, "longitude")
    }

    opts =
      case Map.get(args, "actor_uuid") do
        actor when is_binary(actor) -> [expect: expect, actor_uuid: actor]
        _ -> [expect: expect]
      end

    with %{} = location <- Locations.get_location(uuid) || {:error, :location_not_found},
         true <- Geocoding.current?(location, expect) || {:error, :stale},
         {:ok, _location} <- Geocoding.geocode_now(location, opts) do
      :ok
    else
      {:error, reason} when reason in [:location_not_found, :stale, :no_geocoder, :no_address] ->
        {:cancel, reason}

      {:error, :not_found} ->
        {:cancel, :not_found}

      {:error, :invalid_result} ->
        {:cancel, :invalid_result}

      {:error, %Ecto.Changeset{}} ->
        {:cancel, :invalid_coordinates}

      {:error, reason} ->
        {:error, reason}
    end
  end
end
