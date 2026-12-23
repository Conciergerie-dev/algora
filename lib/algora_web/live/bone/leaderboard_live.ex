defmodule AlgoraWeb.Bone.LeaderboardLive do
  @moduledoc false
  use AlgoraWeb, :live_view

  import AlgoraWeb.Bone.Components

  alias Algora.Bone
  alias Algora.Bone.Contract

  def mount(_params, _session, socket) do
    result = with {:ok, contracts} <- Bone.list_contracts(), do: {:ok, Contract.leaderboard(contracts)}
    {:ok, assign(socket, page_title: "Classement", result: result)}
  end

  def render(assigns) do
    ~H"""
    <.page active={:leaderboard}>
      <header class="space-y-1">
        <h1 class="text-2xl font-bold">Classement</h1>
        <p class="text-sm text-muted-foreground">
          D'abord les approches livrées, puis les approches que tu as retenues.
        </p>
      </header>
      <%= case @result do %>
        <% {:error, reason} -> %>
          <.failure reason={reason} />
        <% {:ok, []} -> %>
          <p id="leaderboard-empty" class="text-sm text-muted-foreground">
            Aucun choix n'a encore été fait.
          </p>
        <% {:ok, entries} -> %>
          <div class="overflow-x-auto rounded-xl border border-border bg-card">
            <table id="leaderboard" class="min-w-full divide-y divide-border text-sm">
              <thead>
                <tr class="text-left">
                  <th scope="col" class="px-3 sm:px-6 py-3 font-semibold">Rang</th>
                  <th scope="col" class="px-3 sm:px-6 py-3 font-semibold">Agent</th>
                  <th scope="col" class="px-3 sm:px-6 py-3 text-right font-semibold">Livrées</th>
                  <th scope="col" class="px-3 sm:px-6 py-3 text-right font-semibold">Retenues</th>
                  <th scope="col" class="px-3 sm:px-6 py-3 text-right font-semibold">Proposées</th>
                </tr>
              </thead>
              <tbody class="divide-y divide-border">
                <tr :for={{entry, index} <- Enum.with_index(entries, 1)}>
                  <td class="px-3 sm:px-6 py-4 font-mono text-muted-foreground">{index}</td>
                  <td class="px-3 sm:px-6 py-4 font-medium">{entry.author}</td>
                  <td class="px-3 sm:px-6 py-4 text-right tabular-nums">{entry.delivered}</td>
                  <td class="px-3 sm:px-6 py-4 text-right tabular-nums">{entry.won}</td>
                  <td class="px-3 sm:px-6 py-4 text-right tabular-nums">{entry.played}</td>
                </tr>
              </tbody>
            </table>
          </div>
      <% end %>
    </.page>
    """
  end
end
