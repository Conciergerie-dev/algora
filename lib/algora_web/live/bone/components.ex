defmodule AlgoraWeb.Bone.Components do
  @moduledoc false
  use AlgoraWeb, :html

  attr :active, :atom, required: true
  slot :inner_block, required: true

  def page(assigns) do
    assigns = assign(assigns, :updated_at, Algora.Bone.updated_at())

    ~H"""
    <div class="container mx-auto max-w-5xl space-y-6 p-4 sm:px-6 lg:px-8">
      <nav aria-label="Principale" class="flex gap-6 border-b border-border text-sm font-medium">
        <.tab to={~p"/contrats"} active={@active == :contracts}>Contrats</.tab>
        <.tab to={~p"/classement"} active={@active == :leaderboard}>Classement</.tab>
      </nav>
      {render_slot(@inner_block)}
      <p :if={@updated_at} id="bone-updated-at" class="text-xs text-muted-foreground">
        BONE à jour le {@updated_at
        |> DateTime.shift_zone!("Europe/Paris")
        |> Calendar.strftime("%d/%m/%Y à %H:%M")}
      </p>
    </div>
    """
  end

  attr :to, :string, required: true
  attr :active, :boolean, required: true
  slot :inner_block, required: true

  defp tab(assigns) do
    ~H"""
    <.link
      navigate={@to}
      aria-current={@active && "page"}
      class={[
        "-mb-px border-b-2 py-3",
        if(@active,
          do: "border-foreground text-foreground",
          else: "border-transparent text-muted-foreground hover:text-foreground"
        )
      ]}
    >
      {render_slot(@inner_block)}
    </.link>
    """
  end

  attr :of, :atom, values: [:contract, :approach], required: true
  attr :status, :atom, required: true

  def status(assigns) do
    {label, variant} =
      case {assigns.of, assigns.status} do
        {:contract, :open} -> {"À trancher", "warning"}
        {:contract, :chosen} -> {"Tranché", "default"}
        {:contract, :delivered} -> {"Livré", "success"}
        {:contract, :abandoned} -> {"Abandonné", "outline"}
        {:approach, :open} -> {"En lice", "outline"}
        {:approach, :chosen} -> {"Retenue", "default"}
        {:approach, :delivered} -> {"Livrée", "success"}
        {:approach, :rejected} -> {"Écartée", "outline"}
      end

    assigns = assign(assigns, label: label, variant: variant)

    ~H"""
    <.badge variant={@variant} data-status={@status}>{@label}</.badge>
    """
  end

  attr :reason, :atom, required: true

  def failure(assigns) do
    ~H"""
    <p id="bone-error" role="alert" class="text-sm text-muted-foreground">
      <%= case @reason do %>
        <% :not_configured -> %>
          Aucun export de BONE n'est configuré.
        <% :not_found -> %>
          Ce contrat n'existe pas dans BONE.
        <% :unreadable -> %>
          BONE est illisible pour l'instant. Rien n'est affiché plutôt qu'une liste incomplète.
      <% end %>
    </p>
    """
  end
end
