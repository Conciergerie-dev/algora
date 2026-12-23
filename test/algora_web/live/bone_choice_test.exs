defmodule AlgoraWeb.BoneChoiceTest do
  use AlgoraWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Algora.Accounts.User
  alias Algora.Bone
  alias Algora.Bone.Choice
  alias Algora.Bone.Importer
  alias Algora.Repo
  alias Algora.Workspace.Ticket

  @fixtures "test/support/fixtures/bone"
  @chooser "chef@example.org"

  setup do
    configure("#{@fixtures}/all.json")
    Application.put_env(:algora, :bone_only, true)
    Application.put_env(:algora, :bone_mail_from, "algora@example.org")

    on_exit(fn ->
      Application.delete_env(:algora, Bone)
      Application.put_env(:algora, :bone_only, false)
    end)

    {:ok, _, _} = Importer.run()
    :ok
  end

  defp configure(export) do
    Application.put_env(:algora, Bone, exports: [export], maildir: "#{@fixtures}/maildir", chooser: @chooser)
  end

  defp path(title) do
    ticket = Repo.get_by!(Ticket, title: title)
    Repo.get_by!(Algora.Bounties.Bounty, ticket_id: ticket.id).ticket_id == ticket.id && ticket.url
  end

  defp ask_code(conn, email) do
    {:ok, view, _} = live(conn, "/auth/login")
    view |> form("#send_login_code_form", user: %{email: email}) |> render_submit()
    view
  end

  defp enter(view, code), do: view |> form("#send_login_code_form", user: %{login_code: code}) |> render_submit()

  defp sign_in(conn) do
    view = ask_code(conn, @chooser)
    assert_received {:email, %{subject: <<code::binary-size(6), _::binary>>, from: {_, "algora@example.org"}}}
    {:error, {:redirect, %{to: to}}} = enter(view, code)
    conn = get(conn, to)
    assert redirected_to(conn) == "/projects"
    conn
  end

  test "the code opens the one account, which may choose, change its mind, and nothing more", %{conn: conn} do
    conn = sign_in(conn)
    {:ok, view, html} = live(conn, path("Choisir la langue"))
    refute html =~ ~r/Reward|Stripe/
    refute render_hook(view, "reward", %{}) =~ "Reward"
    render_hook(view, "send_message", %{"message" => "perdu"})
    refute Repo.get_by(Algora.Chat.Message, content: "perdu")
    assert has_element?(view, "#choice", "$30")

    choose = fn id, reason ->
      view |> form("#choice-form", choice: %{approach: id, reason: reason}) |> render_submit()
    end

    choose.("t3a@x.org", "")
    assert has_element?(view, "#choice-pending", "Approche A")
    choose.("t3b@x.org", "!Canceled.\nplus simple")
    assert has_element?(view, "#choice-pending", "Approche B")

    assert [%{task_message_id: "t3@x.org", approach_message_id: "t3b@x.org", reason: "Canceled.\nplus simple"}] =
             Repo.all(Choice)

    # Kept across an import and a new visit.
    {:ok, _, _} = Importer.run()
    {:ok, view, _} = live(conn, path("Choisir la langue"))
    assert has_element?(view, "#choice-pending", "Approche B")
  end

  test "every open page also works once signed in", %{conn: conn} do
    conn = sign_in(conn)

    for path <- ~w(/projects /bounties /leaderboard /auth/login /projet-7/home /projet-7/bounties
                   /projet-7/leaderboard /projet-7/team /agent-1/profile) do
      assert get(conn, path).status == 200, path
    end

    assert conn |> get("/auth/logout") |> redirected_to()
  end

  test "anyone else reads, and cannot choose even by sending the event", %{conn: conn} do
    {:ok, view, _} = live(conn, path("Choisir la langue"))
    assert has_element?(view, "#choice")
    refute has_element?(view, "#choice input, #choice button, #choice textarea")
    render_hook(view, "choose", %{"choice" => %{"approach" => "t3a@x.org"}})
    assert Repo.all(Choice) == []
  end

  test "another address gets no mail, no account, and the same screen", %{conn: conn} do
    view = ask_code(conn, "autre@example.org")
    refute_received {:email, _}
    assert render(view) =~ "Check your email"
    assert enter(view, "123456") =~ "Invalid login code"
    # Even a link signed by the server is refused.
    link = AlgoraWeb.UserAuth.generate_login_path("autre@example.org", "/projects")
    refute conn |> get(link) |> get_session(:user_id)
    refute Repo.get_by(User, email: "autre@example.org")
  end

  test "nobody signs in when no address is set" do
    Application.put_env(:algora, Bone, [])
    refute Bone.chooser?("")
    refute Bone.chooser?(nil)
    refute Bone.chooser?(@chooser)
  end

  test "no choice once BONE holds one, or for an approach of another task", %{conn: conn} do
    {:ok, view, _} = live(sign_in(conn), path("Choisir la langue"))
    render_hook(view, "choose", %{"choice" => %{"approach" => "t1a@x.org"}})
    assert Repo.all(Choice) == []

    # BONE decides while the page is open.
    reports = "#{@fixtures}/all.json" |> File.read!() |> Jason.decode!()

    decided =
      Enum.map(reports["reports"], &if(&1["message-id"] == "<t3a@x.org>", do: Map.put(&1, "acked", "x@x"), else: &1))

    file = Path.join(System.tmp_dir!(), "bone-choice-#{System.pid()}-#{System.unique_integer([:positive])}.json")
    File.write!(file, Jason.encode!(%{reports: decided}))
    on_exit(fn -> File.rm(file) end)
    configure(file)
    {:ok, _, _} = Importer.run()

    assert render_hook(view, "choose", %{"choice" => %{"approach" => "t3b@x.org"}}) =~ "déjà fait dans BONE"
    assert Repo.all(Choice) == []
    {:ok, view, _} = live(conn, path("Choisir la langue"))
    refute has_element?(view, "#choice")
  end

  describe "GET /bone/choices" do
    @token String.duplicate("a", 32)

    defp choices(conn, token), do: conn |> put_req_header("authorization", "Bearer #{token}") |> get("/bone/choices")

    defp with_token(token) do
      config = Application.get_env(:algora, Bone)
      Application.put_env(:algora, Bone, Keyword.put(config, :choices_token, token))
    end

    test "gives Jarvis the choices BONE does not hold yet", %{conn: conn} do
      with_token(@token)
      assert conn |> choices(@token) |> json_response(200) == %{"choices" => []}

      ticket = Repo.get_by!(Ticket, title: "Choisir la langue")
      {:ok, _} = Choice.save(ticket.id, "t3b@x.org", "plus simple")

      assert %{"choices" => [choice]} = conn |> choices(@token) |> json_response(200)
      assert %{"task" => "t3@x.org", "approach" => "t3b@x.org", "reason" => "plus simple"} = choice

      # Written in BONE since: no approach is left to choose.
      Repo.update!(Ecto.Changeset.change(ticket, provider_meta: %{"approaches" => []}))
      assert conn |> choices(@token) |> json_response(200) == %{"choices" => []}
    end

    test "nothing without the token, nor when none is set", %{conn: conn} do
      with_token(@token)
      assert choices(conn, "wrong").status == 401
      assert get(conn, "/bone/choices").status == 401
      assert post(conn, "/bone/choices", %{}).status == 404

      for unset <- [nil, "", "short"] do
        with_token(unset)
        assert choices(conn, unset || "").status == 404
      end
    end
  end
end
