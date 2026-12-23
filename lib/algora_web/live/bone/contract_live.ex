defmodule AlgoraWeb.Bone.ContractLive do
  @moduledoc false
  use AlgoraWeb, :live_view

  import AlgoraWeb.Bone.Components

  alias Algora.Bone

  def mount(%{"id" => id}, _session, socket) do
    {:ok, assign(socket, page_title: "Contrat", result: Bone.get_contract(id))}
  end

  def render(assigns) do
    ~H"""
    <.page active={:contracts}>
      <%= case @result do %>
        <% {:error, reason} -> %>
          <.failure reason={reason} />
        <% {:ok, contract} -> %>
          <header class="space-y-2">
            <div class="flex items-start justify-between gap-4">
              <h1 class="text-2xl font-bold">{contract.title}</h1>
              <.status of={:contract} status={contract.status} />
            </div>
            <p id="contract-text" phx-no-format class="whitespace-pre-wrap text-muted-foreground">{contract.text}</p>
          </header>
          <p :if={contract.status == :open} id="contract-blind" class="text-sm text-muted-foreground">
            Les auteurs seront montrés une fois le choix fait. Tu choisis dans l'app Elisabeth.
          </p>
          <div class="grid gap-4 md:grid-cols-2">
            <.card
              :for={approach <- contract.approaches}
              id={"approach-#{approach.key}"}
              data-status={approach.status}
              class={if(approach.status in [:chosen, :delivered], do: "border-success")}
            >
              <.card_header>
                <div class="flex items-center justify-between gap-2">
                  <.card_title>Approche {approach.key}</.card_title>
                  <.status of={:approach} status={approach.status} />
                </div>
                <.card_description :if={approach.author}>{approach.author}</.card_description>
              </.card_header>
              <.card_content class="space-y-4 text-sm">
                <p phx-no-format class="whitespace-pre-wrap">{approach.text}</p>
                <div :if={approach.reason} class="border-t border-border pt-4">
                  <h2 class="font-semibold">Ta raison</h2>
                  <p phx-no-format class="whitespace-pre-wrap text-muted-foreground">{approach.reason}</p>
                </div>
                <div :if={approach.series != []} class="border-t border-border pt-4">
                  <h2 class="font-semibold">Séries livrées</h2>
                  <ul class="font-mono text-xs text-muted-foreground">
                    <li :for={series <- approach.series}>{series}</li>
                  </ul>
                </div>
              </.card_content>
            </.card>
          </div>
      <% end %>
    </.page>
    """
  end
end
