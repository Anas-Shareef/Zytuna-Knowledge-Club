import { createFileRoute } from "@tanstack/react-router";

import { ChitDrawViewer } from "@/components/chit-draw-viewer";

export const Route = createFileRoute("/chit-draw/$token")({
  head: () => ({ meta: [{ title: "Zytuna — Chit Draw Room" }] }),
  component: ChitDrawRoute,
});

function ChitDrawRoute() {
  const { token } = Route.useParams();
  return <ChitDrawViewer token={token} />;
}
