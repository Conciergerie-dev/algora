defmodule Algora.Bone.Mail do
  @moduledoc """
  Reads the few parts we need from a raw mail (pure): the author's name and the text.
  BONE keeps a single name per address, so the author of an approach is only in its own mail.
  """

  # `jarvis?`: written by Jarvis itself; its relay strips that header from what an agent sends.
  defstruct [:message_id, :in_reply_to, :name, :address, :text, jarvis?: false]

  def parse(raw) do
    {head, body} =
      case raw |> String.replace("\r\n", "\n") |> String.split("\n\n", parts: 2) do
        [head, body] -> {head, body}
        [head] -> {head, ""}
      end

    headers = headers(head)
    {name, address} = from(headers["from"] || "")

    %__MODULE__{
      message_id: normalize(headers["message-id"]),
      in_reply_to: normalize(headers["in-reply-to"]),
      name: name,
      address: address,
      jarvis?: headers["x-jarvis-session"] == "jarvis",
      text: decode(body, headers["content-transfer-encoding"])
    }
  end

  def normalize(nil), do: nil
  def normalize(id), do: id |> String.trim() |> String.trim("<") |> String.trim(">") |> String.downcase()

  defp headers(head) do
    head
    |> String.replace(~r/\n[ \t]+/, " ")
    |> String.split("\n")
    |> Enum.flat_map(fn line ->
      case String.split(line, ":", parts: 2) do
        [name, value] -> [{String.downcase(name), String.trim(value)}]
        _ -> []
      end
    end)
    |> Enum.reverse()
    |> Map.new()
  end

  defp from(value) do
    case Regex.run(~r/\A(.*)<([^>]+)>\s*\z/su, value) do
      [_, name, address] -> {name |> String.trim() |> String.trim("\"") |> words(), String.downcase(address)}
      nil -> {value, String.downcase(value)}
    end
  end

  # shortcut: base64 only (what Jarvis writes), add quoted-printable if another sender appears.
  defp words(name) do
    Regex.replace(~r/=\?utf-8\?b\?([^?]*)\?=\s*/i, name, fn whole, encoded ->
      case Base.decode64(encoded) do
        {:ok, text} -> text
        :error -> whole
      end
    end)
  end

  defp decode(body, encoding) do
    text =
      with "base64" <- String.downcase(encoding || ""),
           {:ok, text} <- Base.decode64(body, ignore: :whitespace) do
        text
      else
        _ -> body
      end

    if String.valid?(text), do: String.trim(text), else: ""
  end
end
