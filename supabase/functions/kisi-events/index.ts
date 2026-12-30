import { readerHandler } from "../_shared/kisi_reader.ts";

Deno.serve(readerHandler(true, (name) => Deno.env.get(name)));
