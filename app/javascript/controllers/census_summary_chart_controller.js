import { Controller } from 'stimulus'

export default class extends Controller {
  async connect() {
    const loading = import(this.data.get('url'))
    this.loading = loading
    const { Chart } = await loading
    if (this.loading !== loading) return

    const { labels, datasets } = JSON.parse(this.data.get('series'))
    const mode = this.data.get('mode')
    const percentages = mode === 'percent'
    const stacked = mode !== 'grouped'
    const numberFormat = new Intl.NumberFormat(document.documentElement.lang || undefined, { maximumFractionDigits: 2 })
    const formatValue = value => `${numberFormat.format(value)}${percentages ? '%' : ''}`
    this.element.hidden = false
    this.chart = new Chart(this.element.querySelector('canvas'), {
      type: 'bar',
      data: {
        labels,
        datasets: datasets.map(({ index, ...dataset }) => ({
          ...dataset,
          backgroundColor: `hsl(${(215 + index * 137.5) % 360} 60% 44%)`,
        })),
      },
      options: {
        indexAxis: 'y',
        maintainAspectRatio: false,
        animation: false,
        scales: {
          x: {
            stacked,
            beginAtZero: true,
            max: percentages ? 100 : undefined,
            ticks: { precision: 0, callback: formatValue },
            title: { display: true, text: this.data.get('axis-title') },
          },
          y: {
            stacked,
            grid: { display: false },
            ticks: {
              autoSkip: false,
              callback: value => labels[value].length > 24 ? `${labels[value].slice(0, 23)}…` : labels[value],
            },
          },
        },
        plugins: {
          legend: { position: 'bottom', maxHeight: 100 },
          tooltip: { callbacks: { label: ({ dataset, parsed }) => `${dataset.label}: ${formatValue(parsed.x)}` } },
        },
      },
    })
  }

  disconnect() {
    this.loading = null
    this.chart?.destroy()
    this.chart = null
    this.element.hidden = true
  }
}
