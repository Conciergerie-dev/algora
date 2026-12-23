defmodule Algora.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  alias Algora.Bone.Importer
  alias AlgoraCloud.Workers.SyncCandidates

  @impl true
  def start(_type, _args) do
    :ok = Appsignal.Logger.Handler.add("phoenix")
    :ok = Appsignal.Phoenix.LiveView.attach()

    children = if Algora.Bone.only?(), do: bone_children(), else: children()

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Algora.Supervisor]
    Supervisor.start_link(children, opts)
  end

  defp bone_children do
    [
      # The login code: its mail and its attempts.
      {Finch, name: Algora.Finch},
      Algora.RateLimit,
      AlgoraWeb.Telemetry,
      Algora.Repo,
      {Phoenix.PubSub, name: Algora.PubSub},
      TwMerge.Cache,
      Importer,
      AlgoraWeb.Endpoint
    ]
  end

  defp bone_importer do
    if Application.get_env(:algora, Algora.Bone, [])[:exports] in [nil, []], do: [], else: [Importer]
  end

  defp children do
    children =
      [
        {NodeJS.Supervisor, [path: LiveSvelte.SSR.NodeJS.server_path(), pool_size: 4]},
        AlgoraWeb.Telemetry,
        Algora.Repo,
        {Oban,
         :algora
         |> Application.fetch_env!(Oban)
         |> Keyword.put(:plugins, [
           {Oban.Plugins.Cron,
            timezone: "America/Los_Angeles",
            crontab:
              [{"0 3 * * *", Algora.Bounties.Jobs.SyncOpenBounties}] ++
                if(Code.ensure_loaded?(SyncCandidates),
                  do: [{"0 * * * *", SyncCandidates}],
                  else: []
                )}
         ])},
        {DNSCluster, query: Application.get_env(:algora, :dns_cluster_query) || :ignore},
        {Phoenix.PubSub, name: Algora.PubSub},
        # Start the Finch HTTP client for sending emails
        {Finch, name: Algora.Finch},
        # Task supervisor for background jobs
        {Task.Supervisor, name: Algora.TaskSupervisor},
        Algora.Github.TokenPool,
        Algora.Github.Poller.RootSupervisor,
        Algora.ScreenshotQueue,
        Algora.RateLimit,
        AlgoraWeb.Data.HomeCache,
        # Start to serve requests, typically the last entry
        AlgoraWeb.Endpoint,
        Algora.Stargazer,
        TwMerge.Cache,
        UAInspector.Supervisor
      ] ++ Algora.Cloud.start() ++ bone_importer()

    case Application.get_env(:algora, :cloudflare_tunnel) do
      nil -> children
      "" -> children
      tunnel -> children ++ [{Algora.Tunnel, tunnel}]
    end
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    AlgoraWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
