<script setup lang="ts">
import source from '~~/content/cgu.md?raw'

useHead({ title: 'Conditions générales d\'utilisation' })
</script>

<template>
  <section class="section">
    <div class="wrap"><TexteLegal :source="source" /></div>
  </section>
</template>
