defmodule SlopDimension.TestStoryboardWriter do
  def write(_content, :chat, _opts) do
    {:ok,
     %{
       object: %{
         "narration" => "Bro spawned the banana shark; the group chat is absolutely cooked.",
         "captions" => ["BANANA SHARK SPAWNED", "LORE JUST MUTATED", "CHAT IS FULLY COOKED"],
         "prompts" => [
           "Hyper-saturated 3D Tralalero-style sneaker shark crashes through a banana supermarket, fisheye smash zoom and glossy fruit explosions",
           "The shark mutates into a winged pineapple DJ while capybaras whip-pan across a deep-fried neon dance floor",
           "Maximum-chaos payoff as watermelon crocodiles launch confetti from tiny scooters under excessive cinematic rim light"
         ]
       },
       model: "test:storyboard"
     }}
  end

  def write(_content, :feed, _opts) do
    {:ok,
     %{
       object: %{
         "narration" =>
           "Breaking: the crocodile bureau deployed tactical pineapples, and the entire timeline is now aggressively overcooked.",
         "captions" => [
           "CROCODILE BUREAU ARRIVED",
           "TACTICAL FRUIT DEPLOYED",
           "TIMELINE: OVERCOOKED"
         ],
         "prompts" => [
           "Bombardiro-style crocodile anchors a chaotic fruit newsroom, fisheye lens, deep-fried color, glossy 3D toy texture",
           "Chimpanzini Bananini slams a pineapple emergency button as kiwi birds whip-pan through sticker explosions",
           "Maximum-chaos payoff with dancing espresso giraffes, watermelon helicopters, smash zoom, and absurd golden rim light"
         ]
       },
       model: "test:storyboard"
     }}
  end
end
