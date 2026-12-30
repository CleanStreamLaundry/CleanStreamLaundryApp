import { readerHandler } from "../_shared/kisi_reader.ts";

Deno.serve(readerHandler(false, (name) => Deno.env.get(name)));
