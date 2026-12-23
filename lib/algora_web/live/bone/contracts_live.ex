defmodule AlgoraWeb.Bone.ContractsLive do
  @moduledoc false
  use AlgoraWeb, :live_view

  import AlgoraWeb.Bone.Components

  alias Algora.Bone

  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "Contrats", result: Bone.list_contracts())}
  end

  def render(assigns) do
    ~H"""
    <.page active={:contracts}>
      <h1 class="text-2xl font-bold">Contrats</h1>
      <%= case @result do %>
        <% {:error, reason} -> %>
          <.failure reason={reason} />
        <% {:ok, []} -> %>
          <p id="contracts-empty" class="text-sm text-muted-foreground">
            Aucune tâche n'a encore deux approches en concurrence.
          </p>
        <% {:ok, contracts} -> %>
          <ul id="contracts" class="divide-y divide-border rounded-xl border border-border bg-card">
            <li :for={contract <- contracts} id={"contract-#{contract.id}"}>
              <.link
                navigate={~p"/contrats/#{contract.id}"}
                class="flex items-center justify-between gap-4 px-6 py-4 hover:bg-muted/50"
              >
                <span class="font-medium">{contract.title}</span>
                <span class="flex shrink-0 items-center gap-3 text-sm text-muted-foreground">
                  <span :if={winner = winner(contract)}>{winner.author}</span>
                  <.status of={:contract} status={contract.status} />
                </span>
              </.link>
            </li>
          </ul>
      <% end %>
    </.page>
    """
  end

  defp winner(contract), do: Enum.find(contract.approaches, &(&1.status in [:chosen, :delivered]))
end
